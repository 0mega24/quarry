package plan

import (
	"context"
	"encoding/json"
	"github.com/0mega24/bedrock/tool"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"
)

// The state as `tofu show -json` gives it: a container with a data volume, and a VM.
const movesState = `{"values":{"root_module":{"resources":[
 {"type":"proxmox_virtual_environment_container","name":"ct","values":{"vm_id":201,"node_name":"pve-1",
  "disk":[{"datastore_id":"local","path_in_datastore":"local:201/vm-201-disk-0.raw"}],
  "mount_point":[{"path":"/srv/data","volume":"tank:subvol-201-disk-1"}]}},
 {"type":"proxmox_virtual_environment_vm","name":"vm","values":{"vm_id":202,"node_name":"pve-1",
  "disk":[{"interface":"scsi0","datastore_id":"local"},{"interface":"scsi1","datastore_id":"tank"}],
  "efi_disk":[{"datastore_id":"local"}],"initialization":[{"datastore_id":"local"}]}}]}}}`

// config builds main.tf.json for the two guests: ctRoot, ctData are the container's storages; vmNode,
// vmRoot, vmData the VM's.
func config(ctRoot, ctData, vmNode, vmRoot, vmData string) string {
	r := strings.NewReplacer("CTROOT", ctRoot, "CTDATA", ctData, "VMNODE", vmNode, "VMROOT", vmRoot, "VMDATA", vmData)
	return r.Replace(`{"resource":{
 "proxmox_virtual_environment_container":{"ct":{"node_name":"pve-1","vm_id":201,
  "disk":{"datastore_id":"CTROOT"},"mount_point":[{"path":"/srv/data","volume":"CTDATA"}]}},
 "proxmox_virtual_environment_vm":{"vm":{"node_name":"VMNODE","vm_id":202,
  "disk":[{"interface":"scsi0","datastore_id":"VMROOT"},{"interface":"scsi1","datastore_id":"VMDATA"}],
  "efi_disk":{"datastore_id":"VMROOT"},"initialization":{"datastore_id":"VMROOT"}}}}}`)
}

func TestNeededMoves(t *testing.T) {
	ref := func(typ, id string) string { return "${proxmox_storage_" + typ + "." + id + ".id}" }
	tests := []struct {
		name    string
		state   string
		config  string
		want    []move
		wantErr string
	}{
		{"no state yet", `{}`, config("local", "tank", "pve-1", "local", "tank"), nil, ""},
		{"nothing moves", movesState, config("local", "tank", "pve-1", "local", "tank"), nil, ""},
		{"storage named through its resource", movesState, config("local", ref("zfspool", "tank"), "pve-1", "local", "tank"), nil, ""},
		{"container rootfs", movesState, config("tank", "tank", "pve-1", "local", "tank"),
			[]move{{Guest: "ct", Kind: "volume", VMID: 201, Node: "pve-1", Volume: "local:201/vm-201-disk-0.raw", Storage: "tank"}}, ""},
		{"container mount point", movesState, config("local", ref("dir", "local"), "pve-1", "local", "tank"),
			[]move{{Guest: "ct", Kind: "volume", VMID: 201, Node: "pve-1", Volume: "tank:subvol-201-disk-1", Storage: "local"}}, ""},
		{"vm storage alone: the provider moves the disk", movesState, config("local", "tank", "pve-1", "local", "other"), nil, ""},
		{"vm node alone: the provider migrates", movesState, config("local", "tank", "pve-2", "local", "tank"), nil, ""},
		{"vm node and storage", movesState, config("local", "tank", "pve-2", "local", "tank2"),
			[]move{{Guest: "vm", Kind: "migrate", VMID: 202, Node: "pve-1", Target: "pve-2", Storages: map[string]string{"tank": "tank2"}}}, ""},
		{"vm storage split", strings.Replace(movesState, `"scsi1","datastore_id":"tank"`, `"scsi1","datastore_id":"local"`, 1),
			config("local", "tank", "pve-2", "local", "tank2"), nil,
			"guest vm: storage local would go to both"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var st stateDoc
			var cfg configDoc
			if err := json.Unmarshal([]byte(tt.state), &st); err != nil {
				t.Fatal(err)
			}
			if err := json.Unmarshal([]byte(tt.config), &cfg); err != nil {
				t.Fatal(err)
			}
			got, err := neededMoves(st, cfg)
			if tt.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
					t.Fatalf("neededMoves() error = %v, want it to contain %q", err, tt.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(got, tt.want) {
				t.Errorf("neededMoves() = %+v, want %+v", got, tt.want)
			}
		})
	}
}

// fakeTasks is a Proxmox API where every guest runs and every task ends OK, except a POST to a path
// that ends in fail. It records the calls.
func fakeTasks(t *testing.T, fail string) (proxmox, *[]string) {
	t.Helper()
	var calls []string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		path := strings.TrimPrefix(r.URL.Path, "/api2/json")
		switch {
		case strings.HasSuffix(path, "/status/current"):
			_, _ = io.WriteString(w, `{"data":{"status":"running"}}`)
		case strings.HasSuffix(path, "/config"):
			// Slots can have gaps: mp1 was removed.
			_, _ = io.WriteString(w, `{"data":{"rootfs":"local:201/vm-201-disk-0.raw,size=8G",
				"mp0":"tank:subvol-201-disk-9,mp=/other","mp2":"tank:subvol-201-disk-1,mp=/srv/data"}}`)
		case strings.Contains(path, "/tasks/"):
			_, _ = io.WriteString(w, `{"data":{"status":"stopped","exitstatus":"OK"}}`)
		case r.Method == http.MethodPost:
			_ = r.ParseForm()
			calls = append(calls, path+" "+r.PostForm.Encode())
			if fail != "" && strings.HasSuffix(path, fail) {
				http.Error(w, "storage is full", http.StatusInternalServerError)
				return
			}
			_, _ = io.WriteString(w, `{"data":"UPID:pve-1:1"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	taskPoll = time.Millisecond
	return proxmox{endpoint: srv.URL + "/", token: "u@pve!t=s", client: srv.Client()}, &calls
}

func TestRunMove(t *testing.T) {
	tests := []struct {
		name    string
		m       move
		fail    string
		want    []string
		wantErr string
	}{
		{"running container volume: stop, move the slot that holds it, start",
			move{Guest: "ct", Kind: "volume", VMID: 201, Node: "pve-1", Volume: "tank:subvol-201-disk-1", Storage: "local"}, "",
			[]string{
				"/nodes/pve-1/lxc/201/status/shutdown timeout=120",
				"/nodes/pve-1/lxc/201/move_volume delete=1&storage=local&volume=mp2",
				"/nodes/pve-1/lxc/201/status/start ",
			}, ""},
		{"container volume gone: nothing is done",
			move{Guest: "ct", Kind: "volume", VMID: 201, Node: "pve-1", Volume: "tank:subvol-201-disk-5", Storage: "local"}, "",
			nil, "guest ct: volume tank:subvol-201-disk-5 is not on the guest any more"},
		{"failed volume move: the container starts again",
			move{Guest: "ct", Kind: "volume", VMID: 201, Node: "pve-1", Volume: "tank:subvol-201-disk-1", Storage: "local"}, "/move_volume",
			[]string{
				"/nodes/pve-1/lxc/201/status/shutdown timeout=120",
				"/nodes/pve-1/lxc/201/move_volume delete=1&storage=local&volume=mp2",
				"/nodes/pve-1/lxc/201/status/start ",
			}, "storage is full"},
		{"running VM: live migration with a storage map",
			move{Guest: "vm", Kind: "migrate", VMID: 202, Node: "pve-1", Target: "pve-2", Storages: map[string]string{"tank": "tank2", "a": "b"}}, "",
			[]string{"/nodes/pve-1/qemu/202/migrate online=1&target=pve-2&targetstorage=a%3Ab%2Ctank%3Atank2&with-local-disks=1"}, ""},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			api, calls := fakeTasks(t, tt.fail)
			err := api.runMove(context.Background(), tt.m)
			if tt.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
					t.Errorf("runMove() error = %v, want it to contain %q", err, tt.wantErr)
				}
			} else if err != nil {
				t.Fatal(err)
			}
			if !slices.Equal(*calls, tt.want) {
				t.Errorf("calls = %q, want %q", *calls, tt.want)
			}
		})
	}
}

func TestMoveKeepsOnlyWhatIsLeft(t *testing.T) {
	api, calls := fakeTasks(t, "/move_volume")
	t.Setenv("PROXMOX_VE_ENDPOINT", api.endpoint)
	t.Setenv("PROXMOX_VE_API_TOKEN", api.token)
	t.Setenv("PROXMOX_VE_INSECURE", "true")
	w := &tool.Work{Dir: t.TempDir(), Stdout: io.Discard, Stderr: io.Discard}
	config := []byte(`{}`)
	vm := move{Guest: "vm", Kind: "migrate", VMID: 202, Node: "pve-1", Target: "pve-2", Storages: map[string]string{"tank": "tank2"}}
	ct := move{Guest: "ct", Kind: "volume", VMID: 201, Node: "pve-1", Volume: "tank:subvol-201-disk-1", Storage: "local"}
	saved, err := json.Marshal(savedMoves{Config: sha(config), Moves: []move{vm, ct}})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(w.Path(tool.ConfigFile), config, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(w.Path(movesFile), saved, 0o644); err != nil {
		t.Fatal(err)
	}

	if err := Move(context.Background(), w); err == nil {
		t.Fatal("Move() = nil, want the failed volume move")
	}
	raw, err := os.ReadFile(w.Path(movesFile))
	if err != nil {
		t.Fatal(err)
	}
	var left savedMoves
	if err := json.Unmarshal(raw, &left); err != nil {
		t.Fatal(err)
	}
	// The migration is done and must not run again from its old node.
	if !reflect.DeepEqual(left.Moves, []move{ct}) || left.Config != sha(config) {
		t.Errorf("moves.json after the failure = %+v, want only %v (calls %q)", left, ct, *calls)
	}
}
