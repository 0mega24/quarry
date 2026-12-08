package plan

import (
	"context"
	"encoding/json"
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

func TestImportsWithChanges(t *testing.T) {
	const shown = `[
	  {"address": "proxmox_virtual_environment_container.a", "change": {"actions": ["no-op"],
	    "before": {"vm_id": 241}, "after": {"vm_id": 241}, "importing": {"id": "pve-1/241"}}},
	  {"address": "proxmox_virtual_environment_vm.b", "change": {"actions": ["update"],
	    "before": {"vm_id": 242, "memory": [{"dedicated": 512}]},
	    "after": {"vm_id": 242, "memory": [{"dedicated": 1024}]}, "importing": {"id": "pve-1/242"}}},
	  {"address": "proxmox_virtual_environment_vm.c", "change": {"actions": ["update"],
	    "before": {"cores": 1}, "after": {"cores": 2}}}
	]`
	var changes []importChange
	if err := json.Unmarshal([]byte(shown), &changes); err != nil {
		t.Fatal(err)
	}
	want := []string{`proxmox_virtual_environment_vm.b (update): memory [{"dedicated":512}] -> [{"dedicated":1024}]`}
	if got := importsWithChanges(changes); !slices.Equal(got, want) {
		t.Errorf("importsWithChanges() = %q, want %q", got, want)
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
	var changes []importChange
	if err := json.Unmarshal([]byte(importNoiseJSON), &changes); err != nil {
		t.Fatal(err)
	}
	if got := importsWithChanges(changes); got != nil {
		t.Errorf("importsWithChanges() = %q, want none", got)
	}
	// Memory that is not the default is a change, even where the imported state has no block.
	changes[1].Change.After["memory"] = json.RawMessage(`[{"dedicated": 1024, "floating": 0, "shared": 0}]`)
	want := []string{`proxmox_virtual_environment_vm.b (update): memory [] -> [{"dedicated":1024,"floating":0,"shared":0}]`}
	if got := importsWithChanges(changes); !slices.Equal(got, want) {
		t.Errorf("importsWithChanges() = %q, want %q", got, want)
	}
}
