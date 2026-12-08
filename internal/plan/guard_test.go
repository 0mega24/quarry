package plan

import (
	"context"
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
	used := map[int]bool{301: true}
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
		_, _ = w.Write([]byte(`{"data":[{"vmid":201},{"vmid":9101}]}`))
	}))
	defer srv.Close()

	api := proxmox{endpoint: srv.URL + "/", token: "u@pve!t=secret", client: srv.Client()}
	got, err := api.usedVMIDs(context.Background())
	if err != nil {
		t.Fatalf("usedVMIDs() error = %v", err)
	}
	if !got[201] || !got[9101] || len(got) != 2 {
		t.Errorf("usedVMIDs() = %v, want 201 and 9101", got)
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
