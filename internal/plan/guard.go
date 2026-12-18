// Package plan runs quarry plan and quarry apply: it builds the OpenTofu config with Nix, plans it,
// and refuses a plan that would destroy a guest that is not retired or take over a guest by VMID.
package plan

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/0mega24/bedrock/tool"
	"io"
	"maps"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strconv"
	"strings"
	"time"
)

const (
	containerType = "proxmox_virtual_environment_container"
	vmType        = "proxmox_virtual_environment_vm"
)

// resourceChange is one entry of resource_changes in `tofu show -json` of a saved plan.
type resourceChange struct {
	Type   string `json:"type"`
	Name   string `json:"name"`
	Change struct {
		Actions []string `json:"actions"`
		Before  struct {
			Disk []diskRow `json:"disk"`
		} `json:"before"`
		After struct {
			VMID int       `json:"vm_id"`
			Disk []diskRow `json:"disk"`
		} `json:"after"`
	} `json:"change"`
}

func isGuest(c resourceChange) bool {
	return c.Type == containerType || c.Type == vmType
}

// refusedDeletes names the guests the plan deletes or replaces that are not in quarry.retired.
// prevent_destroy does not cover a guest removed from the data, so this is the guard for it.
func refusedDeletes(changes []resourceChange, retired []string) []string {
	var names []string
	for _, c := range changes {
		if isGuest(c) && slices.Contains(c.Change.Actions, "delete") && !slices.Contains(retired, c.Name) {
			names = append(names, c.Name)
		}
	}
	return names
}

// renamedDeletes names the renamed guests whose resources the plan deletes or replaces. renamed maps
// each address of a renamed guest, old and new, to the guest (locals.quarry_renamed). A rename must
// move every resource; a delete means a moved block is missing or a value forces a new resource.
func renamedDeletes(changes []resourceChange, renamed map[string]string) []string {
	var names []string
	for _, c := range changes {
		name, ok := renamed[c.Type+"."+c.Name]
		if ok && slices.Contains(c.Change.Actions, "delete") && !slices.Contains(names, name) {
			names = append(names, name)
		}
	}
	return names
}

// takenVMIDs lists the VMIDs of new guests (not replacements) that are already in use. The provider
// takes over an existing guest when it is asked to create one with the same VMID.
func takenVMIDs(changes []resourceChange, used map[int]liveGuest) []int {
	var ids []int
	for _, c := range changes {
		if _, ok := used[c.Change.After.VMID]; ok && isGuest(c) && slices.Equal(c.Change.Actions, []string{"create"}) {
			ids = append(ids, c.Change.After.VMID)
		}
	}
	return ids
}

func createsGuest(changes []resourceChange) bool {
	return slices.ContainsFunc(changes, func(c resourceChange) bool {
		return isGuest(c) && slices.Equal(c.Change.Actions, []string{"create"})
	})
}

// droppedDisks names the disks ("guest interface") that an update takes off a VM. The provider
// detaches such a disk, and its data goes with it: a removed mount, or one moved to another slot.
func droppedDisks(changes []resourceChange) []string {
	var dropped []string
	for _, c := range changes {
		if c.Type != vmType || !slices.Equal(c.Change.Actions, []string{"update"}) {
			continue
		}
		for _, d := range c.Change.Before.Disk {
			if !slices.ContainsFunc(c.Change.After.Disk, func(a diskRow) bool { return a.Interface == d.Interface }) {
				dropped = append(dropped, c.Name+" "+d.Interface)
			}
		}
	}
	return dropped
}

// mixesNodeNetworkAndGuests reports a plan that changes node interfaces and guests together. A node
// network reload can cut the node off while guests are created or moved on it, so the network change
// goes alone first.
func mixesNodeNetworkAndGuests(changes []resourceChange) bool {
	changed := func(c resourceChange) bool {
		return !slices.Equal(c.Change.Actions, []string{"no-op"}) && !slices.Equal(c.Change.Actions, []string{"read"})
	}
	var network, guests bool
	for _, c := range changes {
		if !changed(c) {
			continue
		}
		network = network || strings.HasPrefix(c.Type, "proxmox_network_")
		guests = guests || isGuest(c)
	}
	return network && guests
}

// proxmox is the small part of the Proxmox API that quarry calls itself; OpenTofu does the rest.
type proxmox struct {
	endpoint string
	token    string
	client   *http.Client
}

// proxmoxFromEnv uses the provider's own settings, so one set of variables serves both.
func proxmoxFromEnv() (proxmox, error) {
	endpoint, token := os.Getenv("PROXMOX_VE_ENDPOINT"), os.Getenv("PROXMOX_VE_API_TOKEN")
	if endpoint == "" || token == "" {
		return proxmox{}, errors.New("PROXMOX_VE_ENDPOINT and PROXMOX_VE_API_TOKEN are needed to call the Proxmox API")
	}
	transport, ok := http.DefaultTransport.(*http.Transport)
	if !ok {
		return proxmox{}, errors.New("default HTTP transport has an unexpected type")
	}
	transport = transport.Clone()
	if os.Getenv("PROXMOX_VE_INSECURE") == "true" {
		// The user asked for it, as for the provider: a self-signed certificate on a test cluster.
		transport.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} //nolint:gosec
	}
	return proxmox{endpoint: endpoint, token: token, client: &http.Client{Transport: transport, Timeout: 30 * time.Second}}, nil
}

// call sends one API request (a form for POST) and decodes the response's data into out.
func (p proxmox) call(ctx context.Context, method, path string, form url.Values, out any) error {
	var body io.Reader
	if form != nil {
		body = strings.NewReader(form.Encode())
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimSuffix(p.endpoint, "/")+"/api2/json"+path, body)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "PVEAPIToken="+p.token)
	if form != nil {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	resp, err := p.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return fmt.Errorf("%s %s: %s %s", method, path, resp.Status, strings.TrimSpace(string(msg)))
	}
	return json.NewDecoder(resp.Body).Decode(&struct {
		Data any `json:"data"`
	}{out})
}

// usedVMIDs returns every VMID in the cluster (containers, VMs and templates on all nodes) with its
// node and type.
func (p proxmox) usedVMIDs(ctx context.Context) (map[int]liveGuest, error) {
	var guests []struct {
		VMID int    `json:"vmid"`
		Node string `json:"node"`
		Type string `json:"type"`
		Pool string `json:"pool"`
	}
	if err := p.call(ctx, http.MethodGet, "/cluster/resources?type=vm", nil, &guests); err != nil {
		return nil, fmt.Errorf("list guests: %w", err)
	}
	used := make(map[int]liveGuest, len(guests))
	for _, g := range guests {
		used[g.VMID] = liveGuest{Node: g.Node, Type: g.Type, Pool: g.Pool}
	}
	return used, nil
}

// importFills gives, for each import that also updates, the noise attributes with the value the
// update would write. bpg's update of such a block restarts the guest, though the values are the
// ones the guest has. So quarry plans the import with these attributes held and writes the values
// into the state after the apply: the guest is not touched, and the next plan has no change.
func importFills(changes []tool.ImportChange) map[string]map[string]json.RawMessage {
	fills := map[string]map[string]json.RawMessage{}
	for _, c := range changes {
		if c.Change.Importing == nil || !slices.Equal(c.Change.Actions, []string{"update"}) {
			continue
		}
		for _, k := range tool.ChangedKeys(c) {
			after, known := c.Change.After[k]
			// The plan leaves an unknown value out of after; the fill would leave it out of the state.
			if !known || hasUnknown(c.Change.AfterUnknown[k]) || !ImportNoise(c.Type, k, c.Change.Before[k], after) {
				continue
			}
			if fills[c.Address] == nil {
				fills[c.Address] = map[string]json.RawMessage{}
			}
			fills[c.Address][k] = after
		}
	}
	return fills
}

// noiseUpdates names the adopted guests, already in the state, that the plan updates in import noise
// only. That is an import whose fill was lost (fill.json removed): bpg would restart the guest to
// write values it has.
func noiseUpdates(changes []tool.ImportChange, imports []importBlock) []string {
	adopted := map[string]bool{}
	for _, imp := range imports {
		adopted[imp.To] = true
	}
	var names []string
	for _, c := range changes {
		if c.Change.Importing != nil || !adopted[c.Address] || !slices.Equal(c.Change.Actions, []string{"update"}) ||
			(c.Type != containerType && c.Type != vmType) {
			continue
		}
		keys := tool.ChangedKeys(c)
		if !slices.ContainsFunc(keys, func(k string) bool { return !ImportNoise(c.Type, k, c.Change.Before[k], c.Change.After[k]) }) {
			names = append(names, c.Address)
		}
	}
	return names
}

// hasUnknown reports a true leaf in an after_unknown value: a value known only after the apply.
func hasUnknown(v json.RawMessage) bool {
	var tree any
	if json.Unmarshal(v, &tree) != nil {
		return false
	}
	var walk func(any) bool
	walk = func(n any) bool {
		switch n := n.(type) {
		case bool:
			return n
		case []any:
			return slices.ContainsFunc(n, walk)
		case map[string]any:
			return slices.ContainsFunc(slices.Collect(maps.Values(n)), walk)
		}
		return false
	}
	return walk(tree)
}

// importUpdates names the imports that do more than import.
func importUpdates(changes []tool.ImportChange) []string {
	var names []string
	for _, c := range changes {
		if c.Change.Importing != nil && !slices.Equal(c.Change.Actions, []string{"no-op"}) {
			names = append(names, c.Address)
		}
	}
	return names
}

// holdImports adds the attributes of fills to the ignore_changes of their resources in the config.
func holdImports(config []byte, fills map[string]map[string]json.RawMessage) ([]byte, error) {
	var doc map[string]any
	dec := json.NewDecoder(bytes.NewReader(config))
	dec.UseNumber()
	if err := dec.Decode(&doc); err != nil {
		return nil, fmt.Errorf("read %s: %w", tool.ConfigFile, err)
	}
	resources, _ := doc["resource"].(map[string]any)
	for addr, keys := range fills {
		typ, name, _ := strings.Cut(addr, ".")
		ofType, _ := resources[typ].(map[string]any)
		res, ok := ofType[name].(map[string]any)
		if !ok {
			return nil, fmt.Errorf("the plan imports %s, which is not in %s", addr, tool.ConfigFile)
		}
		lifecycle, _ := res["lifecycle"].(map[string]any)
		if lifecycle == nil {
			lifecycle = map[string]any{}
		}
		held, _ := lifecycle["ignore_changes"].([]any)
		for _, k := range slices.Sorted(maps.Keys(keys)) {
			held = append(held, k)
		}
		lifecycle["ignore_changes"] = held
		res["lifecycle"] = lifecycle
	}
	return json.Marshal(doc)
}

// fillAttributes writes the values of fills into the resources of a pulled state that have them,
// with the next serial. A resource not in the state (its import did not run) is left out. It
// reports whether it filled a resource.
func fillAttributes(state []byte, fills map[string]map[string]json.RawMessage) ([]byte, bool, error) {
	var doc map[string]any
	dec := json.NewDecoder(bytes.NewReader(state))
	dec.UseNumber()
	if err := dec.Decode(&doc); err != nil {
		return nil, false, fmt.Errorf("read the state: %w", err)
	}
	resources, _ := doc["resources"].([]any)
	hit := false
	for _, r := range resources {
		res, _ := r.(map[string]any)
		fill := fills[fmt.Sprintf("%v.%v", res["type"], res["name"])]
		instances, _ := res["instances"].([]any)
		if res["mode"] != "managed" || fill == nil || len(instances) != 1 {
			continue
		}
		inst, _ := instances[0].(map[string]any)
		attrs, ok := inst["attributes"].(map[string]any)
		if !ok {
			return nil, false, fmt.Errorf("state of %v.%v has no attributes", res["type"], res["name"])
		}
		for k, v := range fill {
			attrs[k] = v
		}
		hit = true
	}
	if !hit {
		return state, false, nil
	}
	serial, err := strconv.ParseInt(fmt.Sprint(doc["serial"]), 10, 64)
	if err != nil {
		return nil, false, fmt.Errorf("state serial: %w", err)
	}
	doc["serial"] = serial + 1
	out, err := json.MarshalIndent(doc, "", "  ")
	return out, err == nil, err
}

// importDefaults are the values of the blocks that bpg 0.123 leaves out of an imported guest's state
// when every value it reads is one of them (compact JSON; null is unset). Container cores: 0 and 1.
var importDefaults = map[string]map[string]map[string][]string{
	containerType: {
		"console": {"enabled": {"true"}, "tty_count": {"2"}, "type": {`"tty"`}},
		"cpu":     {"architecture": {`"amd64"`}, "cores": {"0", "1"}, "limit": {"0"}, "units": {"0"}},
		"memory":  {"dedicated": {"512"}, "swap": {"0"}},
	},
	vmType: {
		"agent": {"enabled": {"false"}, "timeout": {`"15m"`}, "trim": {"false"}, "type": {`"virtio"`}, "wait_for_ip": {"[]"}},
		"cpu": {"affinity": {`""`}, "architecture": {`""`}, "cores": {"1"}, "flags": {"[]"}, "hotplugged": {"0"},
			"limit": {"0"}, "numa": {"false"}, "sockets": {"1"}, "type": {`"qemu64"`}, "units": {"0"}},
		"memory": {"dedicated": {"512"}, "floating": {"0"}, "hugepages": {`""`}, "keep_hugepages": {"false"}, "shared": {"0"}},
	},
}

// ImportNoise reports a difference that the import of an unchanged guest shows in bpg 0.123, with
// no effect on the guest: an attribute only the provider has (migrate, timeouts), the container
// vm_id that the import leaves unset, and a block at the provider's defaults on one side and left
// out on the other.
func ImportNoise(typ, key string, before, after json.RawMessage) bool {
	if key == "migrate" || strings.HasPrefix(key, "timeout") || (key == "vm_id" && tool.Compact(before) == "null") {
		return true
	}
	defaults, ok := importDefaults[typ][key]
	if !ok {
		return false
	}
	block := after
	if tool.Compact(after) == "[]" {
		block = before
	} else if tool.Compact(before) != "[]" {
		return false
	}
	var rows []map[string]json.RawMessage
	if json.Unmarshal(block, &rows) != nil || len(rows) != 1 {
		return false
	}
	for k, v := range rows[0] {
		if v := tool.Compact(v); v != "null" && !slices.Contains(defaults[k], v) {
			return false
		}
	}
	return true
}

// importBlock is one entry of the config's import list.
type importBlock struct {
	To string `json:"to"`
	ID string `json:"id"`
}

// liveGuest is a VMID in the cluster: its node, type (lxc or qemu) and pool.
type liveGuest struct {
	Node string
	Type string
	Pool string
}

// adoptionErrors checks each guest import that is not in the state yet against the cluster: the
// VMID must be in use, on the node and of the kind the data says. OpenTofu's own error for these
// does not name the cause.
func adoptionErrors(imports []importBlock, inState map[string]bool, live map[int]liveGuest) []string {
	var errs []string
	for _, imp := range imports {
		typ, name, _ := strings.Cut(imp.To, ".")
		if (typ != containerType && typ != vmType) || inState[imp.To] {
			continue
		}
		node, id, _ := strings.Cut(imp.ID, "/")
		vmid, err := strconv.Atoi(id)
		if err != nil {
			errs = append(errs, fmt.Sprintf("guest %s: import ID %q is not node/vmid", name, imp.ID))
			continue
		}
		g, ok := live[vmid]
		want := map[string]string{containerType: "lxc", vmType: "qemu"}[typ]
		switch {
		case !ok:
			errs = append(errs, fmt.Sprintf("guest %s: no guest has VMID %d to adopt", name, vmid))
		case g.Type != want:
			errs = append(errs, fmt.Sprintf("guest %s: VMID %d is a %s, not a %s", name, vmid, kindName(g.Type), kindName(want)))
		case g.Node != node:
			errs = append(errs, fmt.Sprintf("guest %s: VMID %d is on node %s, not %s", name, vmid, g.Node, node))
		}
	}
	return errs
}

// kindName names a Proxmox guest type as the data does.
func kindName(t string) string {
	if t == "lxc" {
		return "container (lxc)"
	}
	return "vm"
}

// guestValues are the values of a guest resource in the config that unreadKeys compares.
type guestValues struct {
	CPU struct {
		Cores *int    `json:"cores"`
		Type  *string `json:"type"`
	} `json:"cpu"`
	Memory struct {
		Swap     *int `json:"swap"`
		Floating *int `json:"floating"`
	} `json:"memory"`
	Agent struct {
		Enabled *bool `json:"enabled"`
	} `json:"agent"`
	Lifecycle struct {
		IgnoreChanges []string `json:"ignore_changes"`
	} `json:"lifecycle"`
}

// unreadKeys compares the live config keys that bpg reads as its default when they are unset with
// the data. Proxmox runs another value for an unset key (all cores, swap 512, kvm64, ballooning,
// no agent setting), and the import plan cannot show the difference: the apply would write it.
func unreadKeys(typ string, live map[string]string, data guestValues) []string {
	var diffs []string
	check := func(key, got, want string) {
		if got != want {
			diffs = append(diffs, fmt.Sprintf("%s: live %s, data %s", key, orUnset(got), want))
		}
	}
	str := func(p *int) string {
		if p == nil {
			return "unset"
		}
		return strconv.Itoa(*p)
	}
	if typ == containerType {
		check("cores", live["cores"], str(data.CPU.Cores))
		check("swap", live["swap"], str(data.Memory.Swap))
		return diffs
	}
	cpuType := "qemu64" // what bpg writes for a null type
	if data.CPU.Type != nil {
		cpuType = *data.CPU.Type
	}
	check("cpu", props(live["cpu"], "cputype")["cputype"], cpuType)
	// balloonMiB = null: the data leaves the balloon as Proxmox has it (ownBalloon in lib/tofu.nix).
	if !slices.Contains(data.Lifecycle.IgnoreChanges, "memory[0].floating") {
		balloon := "0" // what bpg writes for a null floating
		if data.Memory.Floating != nil {
			balloon = strconv.Itoa(*data.Memory.Floating)
		}
		check("balloon", live["balloon"], balloon)
	}
	check("agent", props(live["agent"], "enabled")["enabled"], map[bool]string{true: "1", false: "0"}[data.Agent.Enabled != nil && *data.Agent.Enabled])
	return diffs
}

// keysNotApplied names the adopted guests whose data has SSH keys. quarry never applies them
// (createdOnly in lib/tofu.nix): Proxmox does not show the keys of a guest it did not make.
func keysNotApplied(imports []importBlock, resources map[string]map[string]json.RawMessage) []string {
	var names []string
	for _, imp := range imports {
		typ, name, _ := strings.Cut(imp.To, ".")
		if typ != containerType && typ != vmType {
			continue
		}
		var r struct {
			Initialization struct {
				UserAccount json.RawMessage `json:"user_account"`
			} `json:"initialization"`
		}
		if json.Unmarshal(resources[typ][name], &r) == nil && r.Initialization.UserAccount != nil {
			names = append(names, name)
		}
	}
	return names
}

// Guard is the Guard hook: it refuses a saved plan (shown is `tofu show -json` of it) that deletes
// or replaces a resource of a renamed guest, deletes a guest not in quarry.retired, updates adopted guests in import noise only, detaches a VM disk,
// changes node networks and guests together, or creates a guest whose VMID is in use. The core
// has refused imports that also change what they import before this runs.
func Guard(ctx context.Context, _ *tool.Work, config []byte, shown []byte) error {
	var saved struct {
		ResourceChanges []resourceChange `json:"resource_changes"`
	}
	if err := json.Unmarshal(shown, &saved); err != nil {
		return fmt.Errorf("read the saved plan: %w", err)
	}
	var cfg struct {
		Locals struct {
			Retired []string          `json:"quarry_retired"`
			Renamed map[string]string `json:"quarry_renamed"`
		} `json:"locals"`
		Import []importBlock `json:"import"`
	}
	if err := json.Unmarshal(config, &cfg); err != nil {
		return fmt.Errorf("read %s: %w", tool.ConfigFile, err)
	}
	if names := renamedDeletes(saved.ResourceChanges, cfg.Locals.Renamed); len(names) > 0 {
		return fmt.Errorf("refusing to destroy or replace resources of renamed guests: %s; "+
			"each must move to its new name (renamedFrom) and update in place", strings.Join(names, " "))
	}
	if names := refusedDeletes(saved.ResourceChanges, cfg.Locals.Retired); len(names) > 0 {
		return fmt.Errorf("refusing to destroy guests not in quarry.retired: %s", strings.Join(names, " "))
	}
	var imported struct {
		ResourceChanges []tool.ImportChange `json:"resource_changes"`
	}
	if err := json.Unmarshal(shown, &imported); err != nil {
		return fmt.Errorf("read the saved plan: %w", err)
	}
	if names := noiseUpdates(imported.ResourceChanges, cfg.Import); len(names) > 0 {
		return fmt.Errorf("refusing to update adopted guests in import noise only, which bpg writes with a restart: %s; "+
			"the state lost the values quarry writes after the import (fill.json); remove each from the state "+
			"(tofu -chdir=<work folder> state rm <address>) and plan again to import it again", strings.Join(names, " "))
	}
	if disks := droppedDisks(saved.ResourceChanges); len(disks) > 0 {
		return fmt.Errorf("refusing to detach VM disks, which would lose their data: %s; keep each mount's slot, or retire the guest", strings.Join(disks, ", "))
	}
	if mixesNodeNetworkAndGuests(saved.ResourceChanges) {
		return errors.New("refusing a plan that changes node networks and guests together; apply the node network change alone first")
	}
	if !createsGuest(saved.ResourceChanges) {
		return nil
	}
	api, err := proxmoxFromEnv()
	if err != nil {
		return err
	}
	used, err := api.usedVMIDs(ctx)
	if err != nil {
		return err
	}
	if ids := takenVMIDs(saved.ResourceChanges, used); len(ids) > 0 {
		return fmt.Errorf("refusing to create guests with VMIDs already in use: %v", ids)
	}
	return nil
}
