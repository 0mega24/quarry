package plan

import (
	"context"
	"encoding/json"
	"github.com/0mega24/bedrock/tool"
	"maps"
	"net/http"
	"net/http/httptest"
	"slices"
	"testing"
)

func change(typ, name string, vmid int, actions ...string) resourceChange {
	c := resourceChange{Type: typ, Name: name}
	c.Change.Actions = actions
	c.Change.After.VMID = vmid
	return c
}

const ct, vm, file = "proxmox_virtual_environment_container", "proxmox_virtual_environment_vm",
	"proxmox_virtual_environment_file"

func TestRefusedDeletes(t *testing.T) {
	tests := []struct {
		name    string
		changes []resourceChange
		retired []string
		want    []string
	}{
		{"no deletes", []resourceChange{change(ct, "a", 1, "create")}, nil, nil},
		{"delete not retired", []resourceChange{change(ct, "a", 1, "delete")}, nil, []string{"a"}},
		{"delete retired", []resourceChange{change(vm, "a", 1, "delete")}, []string{"a"}, nil},
		{"replace counts as delete", []resourceChange{change(vm, "b", 1, "delete", "create")}, nil, []string{"b"}},
		{"files may go", []resourceChange{change(file, "tmpl-a", 0, "delete")}, nil, nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := refusedDeletes(tt.changes, tt.retired); !slices.Equal(got, tt.want) {
				t.Errorf("refusedDeletes() = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestTakenVMIDs(t *testing.T) {
	used := map[int]liveGuest{301: {Node: "pve-1", Type: "lxc"}}
	tests := []struct {
		name    string
		changes []resourceChange
		want    []int
	}{
		{"free", []resourceChange{change(ct, "a", 302, "create")}, nil},
		{"taken", []resourceChange{change(vm, "a", 301, "create")}, []int{301}},
		{"replace keeps its own VMID", []resourceChange{change(ct, "a", 301, "delete", "create")}, nil},
		{"update is not a create", []resourceChange{change(ct, "a", 301, "update")}, nil},
		{"files have no VMID", []resourceChange{change(file, "tmpl-a", 0, "create")}, nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := takenVMIDs(tt.changes, used); !slices.Equal(got, tt.want) {
				t.Errorf("takenVMIDs() = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestMixesNodeNetworkAndGuests(t *testing.T) {
	const bridge = "proxmox_network_linux_bridge"
	tests := []struct {
		name    string
		changes []resourceChange
		want    bool
	}{
		{"guests only", []resourceChange{change(ct, "a", 1, "create")}, false},
		{"network only", []resourceChange{change(bridge, "pve-1-vmbr2", 0, "create")}, false},
		{"both change", []resourceChange{change(bridge, "pve-1-vmbr2", 0, "update"), change(vm, "a", 1, "create")}, true},
		{"unchanged guest", []resourceChange{change(bridge, "pve-1-vmbr2", 0, "create"), change(ct, "a", 1, "no-op")}, false},
		{"sdn with guests is fine", []resourceChange{change("proxmox_sdn_vnet", "apps", 0, "create"), change(ct, "a", 1, "create")}, false},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := mixesNodeNetworkAndGuests(tt.changes); got != tt.want {
				t.Errorf("mixesNodeNetworkAndGuests() = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestUsedVMIDs(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api2/json/cluster/resources" || r.URL.Query().Get("type") != "vm" {
			http.NotFound(w, r)
			return
		}
		if r.Header.Get("Authorization") != "PVEAPIToken=u@pve!t=secret" {
			http.Error(w, "no", http.StatusUnauthorized)
			return
		}
		_, _ = w.Write([]byte(`{"data":[{"vmid":201,"node":"pve-1","type":"lxc"},{"vmid":9101,"node":"pve-2","type":"qemu"}]}`))
	}))
	defer srv.Close()

	api := proxmox{endpoint: srv.URL + "/", token: "u@pve!t=secret", client: srv.Client()}
	got, err := api.usedVMIDs(context.Background())
	if err != nil {
		t.Fatalf("usedVMIDs() error = %v", err)
	}
	if got[201] != (liveGuest{Node: "pve-1", Type: "lxc"}) || got[9101] != (liveGuest{Node: "pve-2", Type: "qemu"}) || len(got) != 2 {
		t.Errorf("usedVMIDs() = %v, want 201 on pve-1 and 9101 on pve-2", got)
	}

	api.token = "wrong"
	if _, err := api.usedVMIDs(context.Background()); err == nil {
		t.Error("usedVMIDs() with a bad token: no error, want one")
	}
}

func TestDroppedDisks(t *testing.T) {
	update := func(before, after []string) resourceChange {
		c := change(vm, "vm-01", 202, "update")
		for _, i := range before {
			c.Change.Before.Disk = append(c.Change.Before.Disk, diskRow{Interface: i})
		}
		for _, i := range after {
			c.Change.After.Disk = append(c.Change.After.Disk, diskRow{Interface: i})
		}
		return c
	}
	tests := []struct {
		name    string
		changes []resourceChange
		want    []string
	}{
		{"a disk added", []resourceChange{update([]string{"scsi0", "scsi1"}, []string{"scsi0", "scsi1", "scsi2"})}, nil},
		{"a disk removed", []resourceChange{update([]string{"scsi0", "scsi1"}, []string{"scsi0"})}, []string{"vm-01 scsi1"}},
		{"a slot changed", []resourceChange{update([]string{"scsi0", "scsi1"}, []string{"scsi0", "scsi2"})}, []string{"vm-01 scsi1"}},
		{"a new VM has no disks before", []resourceChange{update(nil, []string{"scsi0"})}, nil},
		{"a retired VM goes whole", []resourceChange{func() resourceChange {
			c := update([]string{"scsi0", "scsi1"}, nil)
			c.Change.Actions = []string{"delete"}
			return c
		}()}, nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := droppedDisks(tt.changes); !slices.Equal(got, tt.want) {
				t.Errorf("droppedDisks() = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestAdoptionErrors(t *testing.T) {
	live := map[int]liveGuest{241: {Node: "pve-1", Type: "lxc"}, 242: {Node: "pve-2", Type: "qemu"}}
	imp := func(to, id string) importBlock { return importBlock{To: to, ID: id} }
	tests := []struct {
		name    string
		imports []importBlock
		inState map[string]bool
		want    []string
	}{
		{"matches", []importBlock{imp(ct+".a", "pve-1/241")}, nil, nil},
		{"not in use", []importBlock{imp(ct+".a", "pve-1/243")},
			nil, []string{"guest a: no guest has VMID 243 to adopt"}},
		{"other node", []importBlock{imp(vm+".b", "pve-1/242")},
			nil, []string{"guest b: VMID 242 is on node pve-2, not pve-1"}},
		{"other kind", []importBlock{imp(vm+".a", "pve-1/241")},
			nil, []string{"guest a: VMID 241 is a container (lxc), not a vm"}},
		{"already in state", []importBlock{imp(vm+".b", "pve-1/242")},
			map[string]bool{vm + ".b": true}, nil},
		{"not a guest", []importBlock{imp("proxmox_haresource.a", "ct:999")}, nil, nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := adoptionErrors(tt.imports, tt.inState, live); !slices.Equal(got, tt.want) {
				t.Errorf("adoptionErrors() = %q, want %q", got, tt.want)
			}
		})
	}
}

// The import of an unchanged container and VM, as bpg 0.123 plans it on the testbed: blocks at the
// provider's defaults are empty in the imported state, and provider-only attributes are unset.
const importNoiseJSON = `[
  {"address": "proxmox_virtual_environment_container.a", "type": "proxmox_virtual_environment_container",
   "change": {"actions": ["update"], "importing": {"id": "pve-1/241"},
    "before": {"console": [{"enabled": true, "tty_count": 2, "type": "tty"}], "cpu": [], "memory": [],
      "migrate": false, "timeout_start": null, "vm_id": null},
    "after": {"console": [], "cpu": [{"architecture": "amd64", "cores": 1, "limit": 0, "units": null}],
      "memory": [{"dedicated": 512, "swap": 0}], "migrate": true, "timeout_start": 300, "vm_id": 241}}},
  {"address": "proxmox_virtual_environment_vm.b", "type": "proxmox_virtual_environment_vm",
   "change": {"actions": ["update"], "importing": {"id": "pve-1/242"},
    "before": {"agent": [], "cpu": [], "memory": [], "migrate": false},
    "after": {"agent": [{"enabled": false, "timeout": "15m", "trim": false, "type": "virtio", "wait_for_ip": []}],
      "cpu": [{"affinity": null, "architecture": null, "cores": 1, "flags": null, "hotplugged": 0, "limit": 0,
        "numa": false, "sockets": 1, "type": "qemu64", "units": null}],
      "memory": [{"dedicated": 512, "floating": 0, "hugepages": null, "keep_hugepages": false, "shared": 0}],
      "migrate": true}}}
]`

func TestImportNoiseIsNoChange(t *testing.T) {
	var changes []tool.ImportChange
	if err := json.Unmarshal([]byte(importNoiseJSON), &changes); err != nil {
		t.Fatal(err)
	}
	for _, c := range changes {
		for _, k := range tool.ChangedKeys(c) {
			if !ImportNoise(c.Type, k, c.Change.Before[k], c.Change.After[k]) {
				t.Errorf("ImportNoise(%s, %s) = false, want noise", c.Address, k)
			}
		}
	}
	// Memory that is not the default is a change, even where the imported state has no block.
	changes[1].Change.After["memory"] = json.RawMessage(`[{"dedicated": 1024, "floating": 0, "shared": 0}]`)
	c := changes[1]
	if ImportNoise(c.Type, "memory", c.Change.Before["memory"], c.Change.After["memory"]) {
		t.Error("ImportNoise() = true for memory that is not the default")
	}
}

func TestImportFills(t *testing.T) {
	var changes []tool.ImportChange
	if err := json.Unmarshal([]byte(importNoiseJSON), &changes); err != nil {
		t.Fatal(err)
	}
	got := importFills(changes)
	want := map[string][]string{
		ct + ".a": {"console", "cpu", "memory", "migrate", "timeout_start", "vm_id"},
		vm + ".b": {"agent", "cpu", "memory", "migrate"},
	}
	if len(got) != len(want) {
		t.Fatalf("importFills() = %v, want keys %v", got, want)
	}
	for addr, keys := range want {
		if k := slices.Sorted(maps.Keys(got[addr])); !slices.Equal(k, keys) {
			t.Errorf("importFills()[%s] keys = %v, want %v", addr, k, keys)
		}
	}
	if v := tool.Compact(got[ct+".a"]["vm_id"]); v != "241" {
		t.Errorf("vm_id fill = %s, want the planned 241", v)
	}
	// A block with a value known only after the apply is not filled: the fill would leave it out.
	unknown := changes[1]
	unknown.Change.AfterUnknown = map[string]json.RawMessage{"cpu": json.RawMessage(`[{"units": true}]`), "agent": json.RawMessage(`[{}]`)}
	if fill := importFills([]tool.ImportChange{unknown})[vm+".b"]; fill["cpu"] != nil || fill["agent"] == nil {
		t.Errorf("importFills() keys = %v, want agent but not cpu", slices.Sorted(maps.Keys(fill)))
	}
	// A real change is not filled: the guard refuses it.
	changes[1].Change.After["memory"] = json.RawMessage(`[{"dedicated": 1024}]`)
	if _, ok := importFills(changes)[vm+".b"]["memory"]; ok {
		t.Error("importFills() fills a real memory change")
	}
}

func TestHoldImports(t *testing.T) {
	config := []byte(`{"resource": {"` + ct + `": {"a": {"vm_id": 241, "lifecycle": {"ignore_changes": ["operating_system"]}}},
	  "` + vm + `": {"b": {"vm_id": 242}}}}`)
	fills := map[string]map[string]json.RawMessage{ct + ".a": {"cpu": nil, "console": nil}, vm + ".b": {"migrate": nil}}
	held, err := holdImports(config, fills)
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Resource map[string]map[string]struct {
			VMID      int `json:"vm_id"`
			Lifecycle struct {
				IgnoreChanges []string `json:"ignore_changes"`
			} `json:"lifecycle"`
		} `json:"resource"`
	}
	if err := json.Unmarshal(held, &doc); err != nil {
		t.Fatal(err)
	}
	if got := doc.Resource[ct]["a"].Lifecycle.IgnoreChanges; !slices.Equal(got, []string{"operating_system", "console", "cpu"}) {
		t.Errorf("container ignore_changes = %v", got)
	}
	if got := doc.Resource[vm]["b"].Lifecycle.IgnoreChanges; !slices.Equal(got, []string{"migrate"}) {
		t.Errorf("vm ignore_changes = %v", got)
	}
	if doc.Resource[ct]["a"].VMID != 241 {
		t.Error("holdImports() lost a value")
	}
	if _, err := holdImports(config, map[string]map[string]json.RawMessage{vm + ".c": {"cpu": nil}}); err == nil {
		t.Error("holdImports() accepts a resource that is not in the config")
	}
}

func TestFillAttributes(t *testing.T) {
	state := []byte(`{"version": 4, "serial": 7, "lineage": "l", "resources": [
	  {"mode": "managed", "type": "` + ct + `", "name": "a", "instances": [{"attributes": {"cpu": [], "vm_id": null, "big": 12345678901234567890}}]},
	  {"mode": "managed", "type": "` + vm + `", "name": "b", "instances": [{"attributes": {"cpu": []}}]}]}`)
	fills := map[string]map[string]json.RawMessage{
		ct + ".a":    {"cpu": json.RawMessage(`[{"cores":1}]`), "vm_id": json.RawMessage(`241`)},
		vm + ".gone": {"cpu": json.RawMessage(`[{"cores":1}]`)},
	}
	filled, hit, err := fillAttributes(state, fills)
	if err != nil || !hit {
		t.Fatalf("fillAttributes() = %v, %v", hit, err)
	}
	if _, hit, _ := fillAttributes(state, map[string]map[string]json.RawMessage{vm + ".gone": nil}); hit {
		t.Error("fillAttributes() reports a fill for a resource not in the state")
	}
	var doc struct {
		Serial    int `json:"serial"`
		Resources []struct {
			Instances []struct {
				Attributes map[string]json.RawMessage `json:"attributes"`
			} `json:"instances"`
		} `json:"resources"`
	}
	if err := json.Unmarshal(filled, &doc); err != nil {
		t.Fatal(err)
	}
	if doc.Serial != 8 {
		t.Errorf("serial = %d, want 8", doc.Serial)
	}
	a, b := doc.Resources[0].Instances[0].Attributes, doc.Resources[1].Instances[0].Attributes
	if tool.Compact(a["cpu"]) != `[{"cores":1}]` || tool.Compact(a["vm_id"]) != "241" || tool.Compact(a["big"]) != "12345678901234567890" {
		t.Errorf("container attributes = %s %s %s", a["cpu"], a["vm_id"], a["big"])
	}
	if tool.Compact(b["cpu"]) != "[]" {
		t.Errorf("vm b was filled: %s", b["cpu"])
	}
}

func TestNoiseUpdates(t *testing.T) {
	var changes []tool.ImportChange
	if err := json.Unmarshal([]byte(importNoiseJSON), &changes); err != nil {
		t.Fatal(err)
	}
	// The same changes after an import whose fill was lost: the guests are in the state.
	for i := range changes {
		changes[i].Change.Importing = nil
	}
	imports := []importBlock{{To: ct + ".a", ID: "pve-1/241"}, {To: vm + ".b", ID: "pve-1/242"}}
	if got := noiseUpdates(changes, imports); !slices.Equal(got, []string{ct + ".a", vm + ".b"}) {
		t.Errorf("noiseUpdates() = %v, want both guests", got)
	}
	if got := noiseUpdates(changes, imports[:1]); !slices.Equal(got, []string{ct + ".a"}) {
		t.Errorf("noiseUpdates() = %v, want only the adopted guest", got)
	}
	// A real change goes through as an update.
	changes[1].Change.After["memory"] = json.RawMessage(`[{"dedicated": 1024}]`)
	if got := noiseUpdates(changes, imports); !slices.Equal(got, []string{ct + ".a"}) {
		t.Errorf("noiseUpdates() = %v, want only the noise-only guest", got)
	}
	// An import in this plan is held and filled (holdImportNoise), not refused here.
	changes[0].Change.Importing = &struct {
		ID string `json:"id"`
	}{ID: "pve-1/241"}
	if got := noiseUpdates(changes, imports); got != nil {
		t.Errorf("noiseUpdates() = %v, want none", got)
	}
}

func TestImportUpdates(t *testing.T) {
	var changes []tool.ImportChange
	if err := json.Unmarshal([]byte(importNoiseJSON), &changes); err != nil {
		t.Fatal(err)
	}
	changes[0].Change.Actions = []string{"no-op"}
	if got := importUpdates(changes); !slices.Equal(got, []string{vm + ".b"}) {
		t.Errorf("importUpdates() = %v", got)
	}
}

func TestUnreadKeys(t *testing.T) {
	one, zero, kvm := 1, 0, "kvm64"
	ctData := guestValues{}
	ctData.CPU.Cores, ctData.Memory.Swap = &one, &zero
	vmData := guestValues{}
	vmData.Agent.Enabled = new(bool)
	// balloonMiB = null in the data, and balloonMiB = 1024.
	vmOwnBalloon, vmFloor := vmData, vmData
	vmOwnBalloon.Lifecycle.IgnoreChanges = []string{"memory[0].floating"}
	floor := 1024
	vmFloor.Memory.Floating = &floor
	tests := []struct {
		name string
		typ  string
		live map[string]string
		data guestValues
		want []string
	}{
		{"container matches", ct, map[string]string{"cores": "1", "swap": "0"}, ctData, nil},
		{"container cores unset", ct, map[string]string{"swap": "0"}, ctData, []string{"cores: live unset, data 1"}},
		{"container swap unset", ct, map[string]string{"cores": "1"}, ctData, []string{"swap: live unset, data 0"}},
		{"vm matches", vm, map[string]string{"cpu": "qemu64", "balloon": "0", "agent": "0"}, vmData, nil},
		{"vm cpu flags", vm, map[string]string{"cpu": "cputype=qemu64,flags=+aes", "balloon": "0", "agent": "enabled=0"}, vmData, nil},
		{"vm cpu unset", vm, map[string]string{"balloon": "0", "agent": "0"}, vmData, []string{"cpu: live unset, data qemu64"}},
		{"vm balloon unset", vm, map[string]string{"cpu": "qemu64", "agent": "0"}, vmData, []string{"balloon: live unset, data 0"}},
		{"vm balloon as Proxmox has it", vm, map[string]string{"cpu": "qemu64", "agent": "0"}, vmOwnBalloon, nil},
		{"vm balloon floor", vm, map[string]string{"cpu": "qemu64", "balloon": "1024", "agent": "0"}, vmFloor, nil},
		{"vm balloon floor unset", vm, map[string]string{"cpu": "qemu64", "agent": "0"}, vmFloor, []string{"balloon: live unset, data 1024"}},
		{"vm agent unset", vm, map[string]string{"cpu": "qemu64", "balloon": "0"}, vmData, []string{"agent: live unset, data 0"}},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := unreadKeys(tt.typ, tt.live, tt.data); !slices.Equal(got, tt.want) {
				t.Errorf("unreadKeys() = %q, want %q", got, tt.want)
			}
		})
	}
	vmData.CPU.Type = &kvm
	if got := unreadKeys(vm, map[string]string{"cpu": "kvm64", "balloon": "0", "agent": "0"}, vmData); got != nil {
		t.Errorf("unreadKeys() with the data's cpu type = %q, want none", got)
	}
}

// An import that replaces is never filled, even when its differences are only bpg's defaults (the
// core refuses it).
func TestImportReplaceIsNotFilled(t *testing.T) {
	var changes []tool.ImportChange
	if err := json.Unmarshal([]byte(importNoiseJSON), &changes); err != nil {
		t.Fatal(err)
	}
	changes[1].Change.Actions = []string{"delete", "create"}
	if _, ok := importFills(changes)[vm+".b"]; ok {
		t.Error("importFills() fills a replace")
	}
}

func TestKeysNotApplied(t *testing.T) {
	resources := map[string]map[string]json.RawMessage{
		ct: {"a": json.RawMessage(`{"initialization": {"user_account": {"keys": ["k"]}}}`)},
		vm: {"b": json.RawMessage(`{"initialization": {"ip_config": []}}`),
			"c": json.RawMessage(`{"initialization": {"user_account": {"keys": ["k"]}}}`)},
	}
	imports := []importBlock{{To: ct + ".a", ID: "pve-1/241"}, {To: vm + ".b", ID: "pve-1/242"}, {To: "proxmox_pool_membership.a"}}
	if got := keysNotApplied(imports, resources); !slices.Equal(got, []string{"a"}) {
		t.Errorf("keysNotApplied() = %q, want [a]", got)
	}
}

func TestRenamedDeletes(t *testing.T) {
	const fw = "proxmox_virtual_environment_firewall_rules"
	renamed := map[string]string{ct + ".a": "a", ct + ".old": "a", fw + ".a": "a", fw + ".old": "a"}
	tests := []struct {
		name    string
		changes []resourceChange
		want    []string
	}{
		{"moved in place", []resourceChange{change(ct, "a", 1, "update"), change(fw, "a", 0, "no-op")}, nil},
		{"guest replaced", []resourceChange{change(ct, "a", 1, "delete", "create")}, []string{"a"}},
		{"old address deleted", []resourceChange{change(fw, "old", 0, "delete"), change(fw, "a", 0, "create")}, []string{"a"}},
		{"named once", []resourceChange{change(ct, "old", 1, "delete"), change(fw, "old", 0, "delete")}, []string{"a"}},
		{"other guests are not renamed", []resourceChange{change(ct, "b", 1, "delete")}, nil},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := renamedDeletes(tt.changes, renamed); !slices.Equal(got, tt.want) {
				t.Errorf("renamedDeletes() = %v, want %v", got, tt.want)
			}
		})
	}
}
