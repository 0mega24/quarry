package plan

import (
	"context"
	"errors"
	"fmt"
	"maps"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strings"
	"time"
)

// move is a change quarry makes through the Proxmox API before OpenTofu, because the provider can only
// make it by replacing the guest (a container volume on another storage) or cannot make it at all (a VM
// migration onto other storage).
type move struct {
	Guest string `json:"guest"`
	Kind  string `json:"kind"` // volume (container) or migrate (VM)
	VMID  int    `json:"vmid"`
	Node  string `json:"node"` // where the guest is now

	// volume: the container volume ID (storage:name) and the storage it goes to. Its slot (rootfs,
	// mpN) is looked up in the live config: the provider's list can skip slots.
	Volume  string `json:"volume,omitempty"`
	Storage string `json:"storage,omitempty"`

	// migrate: the node it goes to, and each storage that changes, old to new.
	Target   string            `json:"target,omitempty"`
	Storages map[string]string `json:"storages,omitempty"`
}

func (m move) String() string {
	if m.Kind == "volume" {
		return fmt.Sprintf("guest %s: move %s to storage %s", m.Guest, m.Volume, m.Storage)
	}
	var pairs []string
	for _, old := range slices.Sorted(maps.Keys(m.Storages)) {
		pairs = append(pairs, old+" to "+m.Storages[old])
	}
	return fmt.Sprintf("guest %s: migrate from %s to %s, storage %s", m.Guest, m.Node, m.Target, strings.Join(pairs, ", "))
}

// storageRow is one storage field of a guest, in the state (a list of one object) and in the config.
type storageRow struct {
	DatastoreID string `json:"datastore_id"`
}

// diskRow is one VM disk, in the state and in the config.
type diskRow struct {
	Interface       string `json:"interface"`
	DatastoreID     string `json:"datastore_id"`
	PathInDatastore string `json:"path_in_datastore"` // the volume ID, storage:name
}

// stateDoc is the part of `tofu show -json` (the state, no plan) that moves need.
type stateDoc struct {
	Values *struct {
		RootModule struct {
			Resources []struct {
				Type   string `json:"type"`
				Name   string `json:"name"`
				Values struct {
					VMID       int       `json:"vm_id"`
					NodeName   string    `json:"node_name"`
					Disk       []diskRow `json:"disk"`
					MountPoint []struct {
						Path   string `json:"path"`
						Volume string `json:"volume"` // storage:volume
					} `json:"mount_point"`
					EFIDisk        []storageRow `json:"efi_disk"`
					Initialization []storageRow `json:"initialization"`
				} `json:"values"`
			} `json:"resources"`
		} `json:"root_module"`
	} `json:"values"`
}

// configDoc is the part of main.tf.json that moves need.
type configDoc struct {
	Resource struct {
		Container map[string]struct {
			Disk       storageRow `json:"disk"`
			MountPoint []struct {
				Path   string `json:"path"`
				Volume string `json:"volume"`
			} `json:"mount_point"`
		} `json:"proxmox_virtual_environment_container"`
		VM map[string]struct {
			NodeName       string     `json:"node_name"`
			Disk           []diskRow  `json:"disk"`
			EFIDisk        storageRow `json:"efi_disk"`
			Initialization storageRow `json:"initialization"`
		} `json:"proxmox_virtual_environment_vm"`
	} `json:"resource"`
}

// A storage quarry creates is named through its resource in the config.
var storageRef = regexp.MustCompile(`^\$\{proxmox_storage_\w+\.([^.]+)\.id\}$`)

func storageID(s string) string {
	if m := storageRef.FindStringSubmatch(s); m != nil {
		return m[1]
	}
	return s
}

// neededMoves compares the state with the config and returns the moves OpenTofu cannot make.
func neededMoves(st stateDoc, cfg configDoc) ([]move, error) {
	if st.Values == nil {
		return nil, nil
	}
	var moves []move
	for _, r := range st.Values.RootModule.Resources {
		v := r.Values
		switch r.Type {
		case containerType:
			c, ok := cfg.Resource.Container[r.Name]
			if !ok {
				continue
			}
			vol := func(volume, storage string) move {
				return move{Guest: r.Name, Kind: "volume", VMID: v.VMID, Node: v.NodeName, Volume: volume, Storage: storage}
			}
			if len(v.Disk) > 0 && v.Disk[0].DatastoreID != storageID(c.Disk.DatastoreID) {
				moves = append(moves, vol(v.Disk[0].PathInDatastore, storageID(c.Disk.DatastoreID)))
			}
			for _, mp := range v.MountPoint {
				for _, want := range c.MountPoint {
					old, _, _ := strings.Cut(mp.Volume, ":")
					if want.Path == mp.Path && old != storageID(want.Volume) {
						moves = append(moves, vol(mp.Volume, storageID(want.Volume)))
					}
				}
			}
		case vmType:
			c, ok := cfg.Resource.VM[r.Name]
			if !ok || c.NodeName == v.NodeName {
				continue
			}
			m, err := migration(r.Name, v.VMID, v.NodeName, c.NodeName, vmStoragePairs(v.Disk, v.EFIDisk, v.Initialization, c.Disk, c.EFIDisk, c.Initialization))
			if err != nil {
				return nil, err
			}
			if m != nil {
				moves = append(moves, *m)
			}
		}
	}
	return moves, nil
}

// vmStoragePairs lists each VM disk's storage in the state and in the config, old then new.
func vmStoragePairs(stDisks []diskRow, stEFI, stInit []storageRow, cfgDisks []diskRow, cfgEFI, cfgInit storageRow) [][2]string {
	var pairs [][2]string
	for _, s := range stDisks {
		for _, c := range cfgDisks {
			if s.Interface == c.Interface {
				pairs = append(pairs, [2]string{s.DatastoreID, storageID(c.DatastoreID)})
			}
		}
	}
	if len(stEFI) > 0 {
		pairs = append(pairs, [2]string{stEFI[0].DatastoreID, storageID(cfgEFI.DatastoreID)})
	}
	if len(stInit) > 0 {
		pairs = append(pairs, [2]string{stInit[0].DatastoreID, storageID(cfgInit.DatastoreID)})
	}
	return pairs
}

// migration is a VM migration to another node that also changes storage, which the provider does not
// do. Proxmox maps storage by storage, not by disk, so one storage cannot go to two places.
func migration(guest string, vmid int, from, to string, pairs [][2]string) (*move, error) {
	mapping := map[string]string{}
	for _, p := range pairs {
		if prev, ok := mapping[p[0]]; ok && prev != p[1] {
			return nil, fmt.Errorf("guest %s: storage %s would go to both %s and %s in one migration; change the node and the storage in two plans", guest, p[0], prev, p[1])
		}
		mapping[p[0]] = p[1]
	}
	maps.DeleteFunc(mapping, func(old, new string) bool { return old == new })
	if len(mapping) == 0 {
		return nil, nil
	}
	return &move{Guest: guest, Kind: "migrate", VMID: vmid, Node: from, Target: to, Storages: mapping}, nil
}

// taskPoll is how often a task's status is read while it runs.
var taskPoll = 2 * time.Second

// task starts a task with a POST and waits until it ends; it fails unless the task ends OK.
func (p proxmox) task(ctx context.Context, node, path string, form url.Values) error {
	var upid string
	if err := p.call(ctx, http.MethodPost, path, form, &upid); err != nil {
		return err
	}
	for {
		var st struct {
			Status     string `json:"status"`
			ExitStatus string `json:"exitstatus"`
		}
		if err := p.call(ctx, http.MethodGet, "/nodes/"+node+"/tasks/"+url.PathEscape(upid)+"/status", nil, &st); err != nil {
			return err
		}
		if st.Status == "stopped" {
			if st.ExitStatus != "OK" {
				return fmt.Errorf("%s: %s", path, st.ExitStatus)
			}
			return nil
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(taskPoll):
		}
	}
}

// runMove makes one move. A running container is stopped for its volume move and started after; a
// running VM migrates live.
func (p proxmox) runMove(ctx context.Context, m move) error {
	kind := "lxc"
	if m.Kind == "migrate" {
		kind = "qemu"
	}
	guest := fmt.Sprintf("/nodes/%s/%s/%d", m.Node, kind, m.VMID)
	var slot string
	if m.Kind == "volume" {
		var err error
		if slot, err = p.volumeSlot(ctx, guest, m.Volume); err != nil {
			return fmt.Errorf("guest %s: %w", m.Guest, err)
		}
	}
	var st struct {
		Status string `json:"status"`
	}
	if err := p.call(ctx, http.MethodGet, guest+"/status/current", nil, &st); err != nil {
		return err
	}
	running := st.Status == "running"

	if m.Kind == "migrate" {
		var pairs []string
		for _, old := range slices.Sorted(maps.Keys(m.Storages)) {
			pairs = append(pairs, old+":"+m.Storages[old])
		}
		form := url.Values{"target": {m.Target}, "with-local-disks": {"1"}, "targetstorage": {strings.Join(pairs, ",")}}
		if running {
			form.Set("online", "1")
		}
		return p.task(ctx, m.Node, guest+"/migrate", form)
	}

	if running {
		if err := p.task(ctx, m.Node, guest+"/status/shutdown", url.Values{"timeout": {"120"}}); err != nil {
			return err
		}
	}
	// delete=1: the old volume goes; otherwise it stays as an unused volume.
	if err := p.task(ctx, m.Node, guest+"/move_volume", url.Values{"volume": {slot}, "storage": {m.Storage}, "delete": {"1"}}); err != nil {
		if running {
			// Also after Ctrl-C: the guest must not stay down because its move failed.
			if serr := p.task(context.WithoutCancel(ctx), m.Node, guest+"/status/start", url.Values{}); serr != nil {
				return errors.Join(err, fmt.Errorf("start again: %w", serr))
			}
		}
		return err
	}
	if running {
		return p.task(ctx, m.Node, guest+"/status/start", url.Values{})
	}
	return nil
}

// volumeSlot finds the slot (rootfs, mpN) of a container volume in the guest's live config. A volume
// that is gone stops the move before it changes anything.
func (p proxmox) volumeSlot(ctx context.Context, guest, volume string) (string, error) {
	var cfg map[string]any
	if err := p.call(ctx, http.MethodGet, guest+"/config", nil, &cfg); err != nil {
		return "", err
	}
	for slot, v := range cfg {
		s, ok := v.(string)
		if !ok || (slot != "rootfs" && !strings.HasPrefix(slot, "mp")) {
			continue
		}
		if id, _, _ := strings.Cut(s, ","); id == volume {
			return slot, nil
		}
	}
	return "", fmt.Errorf("volume %s is not on the guest any more; plan again", volume)
}
