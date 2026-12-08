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
		VMID   int    `json:"vmid"`
		Node   string `json:"node"`
		Type   string `json:"type"`
		Status string `json:"status"`
		Pool   string `json:"pool"`
	}
	if err := p.call(ctx, http.MethodGet, "/cluster/resources?type=vm", nil, &guests); err != nil {
		return nil, fmt.Errorf("list guests: %w", err)
	}
	used := make(map[int]liveGuest, len(guests))
	for _, g := range guests {
		used[g.VMID] = liveGuest{Node: g.Node, Type: g.Type, Status: g.Status, Pool: g.Pool}
	}
	return used, nil
}

// importChange is one entry of resource_changes, with the whole before and after of the object.
type importChange struct {
	Address string `json:"address"`
	Type    string `json:"type"`
	Change  struct {
		Actions   []string                   `json:"actions"`
		Before    map[string]json.RawMessage `json:"before"`
		After     map[string]json.RawMessage `json:"after"`
		Importing *struct {
			ID string `json:"id"`
		} `json:"importing"`
	} `json:"change"`
}

// importsWithChanges describes each object the plan imports and also changes, with the attributes
// that differ. An import must take the object as it is: a change in the same apply is how a
// mistake in the data reaches a live guest.
func importsWithChanges(changes []importChange) []string {
	var lines []string
	for _, c := range changes {
		if c.Change.Importing == nil || slices.Equal(c.Change.Actions, []string{"no-op"}) {
			continue
		}
		keys := slices.Sorted(maps.Keys(c.Change.Before))
		for k := range c.Change.After {
			if _, ok := c.Change.Before[k]; !ok {
				keys = append(keys, k)
			}
		}
		var diffs []string
		for _, k := range keys {
			before, after := compact(c.Change.Before[k]), compact(c.Change.After[k])
			if before != after && !importNoise(c.Type, k, c.Change.Before[k], c.Change.After[k]) {
				diffs = append(diffs, fmt.Sprintf("%s %s -> %s", k, before, after))
			}
		}
		if diffs == nil {
			continue
		}
		lines = append(lines, fmt.Sprintf("%s (%s): %s", c.Address, strings.Join(c.Change.Actions, ", "), strings.Join(diffs, "; ")))
	}
	return lines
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

// importNoise reports a difference that the import of an unchanged guest shows in bpg 0.123, with
// no effect on the guest: an attribute only the provider has (migrate, timeouts), the container
// vm_id that the import leaves unset, and a block at the provider's defaults on one side and left
// out on the other.
func importNoise(typ, key string, before, after json.RawMessage) bool {
	if key == "migrate" || strings.HasPrefix(key, "timeout") || (key == "vm_id" && compact(before) == "null") {
		return true
	}
	defaults, ok := importDefaults[typ][key]
	if !ok {
		return false
	}
	block := after
	if compact(after) == "[]" {
		block = before
	} else if compact(before) != "[]" {
		return false
	}
	var rows []map[string]json.RawMessage
	if json.Unmarshal(block, &rows) != nil || len(rows) != 1 {
		return false
	}
	for k, v := range rows[0] {
		if v := compact(v); v != "null" && !slices.Contains(defaults[k], v) {
			return false
		}
	}
	return true
}

// compact shows an attribute value on one line; the plan leaves out one known only after apply.
func compact(v json.RawMessage) string {
	if len(v) == 0 {
		return "(known after apply)"
	}
	var b bytes.Buffer
	if json.Compact(&b, v) != nil {
		return string(v)
	}
	return b.String()
}

// importBlock is one entry of the config's import list.
type importBlock struct {
	To string `json:"to"`
	ID string `json:"id"`
}

// liveGuest is a VMID in the cluster: its node, type (lxc or qemu), status and pool.
type liveGuest struct {
	Node   string
	Type   string
	Status string
	Pool   string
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
