package plan

import (
	"slices"
	"strings"
	"testing"
)

// The container and VM that tests/e2e/adopt.sh makes, as the testbed shows them.
func testbedContainer() liveData {
	return liveData{
		Name: "e2e-adopt-lxc", Node: "quarry-pve-1", VMID: 241, Type: "lxc", Status: "running",
		Config: map[string]string{
			"arch": "amd64", "cores": "1", "digest": "447de2", "features": "nesting=1", "hostname": "e2e-adopt-lxc",
			"memory": "512", "meta": "ctime=1796761043", "onboot": "1", "ostype": "nixos", "swap": "0",
			"net0":         "name=eth0,bridge=vmbr1,gw=10.99.0.1,hwaddr=02:00:00:00:02:41,ip=10.99.0.71/24,type=veth",
			"rootfs":       "local:241/vm-241-disk-0.raw,size=4G",
			"mp0":          "local:241/vm-241-disk-1.raw,mp=/srv/data,size=1G,backup=0",
			"tags":         "quarry-e2e;web",
			"unprivileged": "1",
		},
	}
}

const testbedContainerNix = `# quarry adopt quarry-pve-1/241: the live guest as quarry data.
{
  quarry.guests.e2e-adopt-lxc = {
    origin = "adopted";
    kind = "lxc";
    node = "quarry-pve-1";
    vmid = 241;
    cores = 1;
    memoryMiB = 512;
    swapMiB = 0;
    unprivileged = true;
    rootfs = {
      storage = "local";
      sizeGiB = 4;
    };
    mounts = {
      "/srv/data" = {
        storage = "local";
        sizeGiB = 1;
        backup = false;
      };
    };
    nics = [
      {
        name = "eth0";
        bridge = "vmbr1";
        mac = "02:00:00:00:02:41";
        ip = "10.99.0.71/24";
        gateway = "10.99.0.1";
      }
    ];
    started = true;
    startOnBoot = true;
    tags = [
      "quarry-e2e"
      "web"
    ];
  };
}
`

func TestAdoptContainer(t *testing.T) {
	nix, unmatched := adoptData(testbedContainer())
	if nix != testbedContainerNix {
		t.Errorf("adoptData() =\n%s\nwant\n%s", nix, testbedContainerNix)
	}
	if unmatched != nil {
		t.Errorf("unmatched = %q, want none", unmatched)
	}
}

func testbedVM() liveData {
	return liveData{
		Name: "e2e-adopt-vm", Node: "quarry-pve-1", VMID: 242, Type: "qemu", Status: "running", Pool: "web",
		Config: map[string]string{
			"agent": "0", "balloon": "0", "bios": "ovmf", "boot": "order=scsi0;ide2;net0", "cores": "2", "cpu": "host",
			"digest": "11d5bf", "efidisk0": "local:242/vm-242-disk-0.raw,efitype=4m,size=528K",
			"ide2": "local:242/vm-242-cloudinit.qcow2,media=cdrom", "ipconfig0": "ip=10.99.0.72/24,gw=10.99.0.1",
			"machine": "q35", "memory": "1024", "meta": "creation-qemu=11.1.3", "name": "e2e-adopt-vm",
			"net0": "virtio=02:00:00:00:02:42,bridge=vmbr1,firewall=1", "onboot": "1", "ostype": "l26",
			"scsi0":   "local:242/vm-242-disk-1.raw,discard=on,iothread=1,size=4G",
			"virtio1": "local:242/vm-242-disk-2.raw,discard=on,iothread=1,serial=data,size=2G",
			"scsihw":  "virtio-scsi-single", "serial0": "socket", "smbios1": "uuid=e31c", "vmgenid": "7631b9",
			"ciuser": "debian", "sshkeys": "ssh-ed25519%20AAAA",
		},
		Firewall: map[string]string{"enable": "1", "policy_in": "DROP", "digest": "x"},
		Rules: []map[string]string{
			{"pos": "0", "type": "in", "action": "ACCEPT", "proto": "tcp", "dport": "22", "enable": "1", "digest": "x"},
			{"pos": "1", "type": "group", "action": "web", "enable": "1"},
		},
		HA:      map[string]string{"sid": "vm:242", "state": "started", "type": "vm", "max_restart": "1"},
		HARules: []map[string]string{{"rule": "quarry-e2e-adopt-vm", "type": "node-affinity", "resources": "vm:242", "nodes": "quarry-pve-1:2,quarry-pve-2:1", "strict": "0"}},
		Jobs:    []map[string]string{{"id": "242-0", "guest": "242", "target": "quarry-pve-2", "type": "local", "schedule": "*/5"}},
	}
}

const testbedVMNix = `# quarry adopt quarry-pve-1/242: the live guest as quarry data.
{
  quarry.guests.e2e-adopt-vm = {
    origin = "adopted";
    kind = "vm";
    node = "quarry-pve-1";
    vmid = 242;
    cores = 2;
    memoryMiB = 1024;
    cpuType = "host";
    guestAgent = false;
    cloudInitUser = "debian";
    rootfs = {
      storage = "local";
      sizeGiB = 4;
    };
    mounts = {
      "/mnt/virtio1" = {
        storage = "local";
        sizeGiB = 2;
        bus = "virtio";
        slot = 1;
        serial = "data";
      };
    };
    nics = [
      {
        bridge = "vmbr1";
        mac = "02:00:00:00:02:42";
        ip = "10.99.0.72/24";
        gateway = "10.99.0.1";
      }
    ];
    started = true;
    startOnBoot = true;
    tags = [ ];
    pool = "web";
    firewall = {
      inputPolicy = "DROP";
      outputPolicy = "ACCEPT";
      rules = [
        {
          direction = "in";
          action = "ACCEPT";
          proto = "tcp";
          dport = "22";
        }
        {
          group = "web";
        }
      ];
    };
    replicateTo = [
      "quarry-pve-2"
    ];
    replicationSchedule = "*/5";
    ha = {
      state = "started";
      nodes = {
        quarry-pve-1 = 2;
        quarry-pve-2 = 1;
      };
      strict = false;
    };
  };
}
`

func TestAdoptVM(t *testing.T) {
	nix, unmatched := adoptData(testbedVM())
	if nix != testbedVMNix {
		t.Errorf("adoptData() =\n%s\nwant\n%s", nix, testbedVMNix)
	}
	if unmatched != nil {
		t.Errorf("unmatched = %q, want none", unmatched)
	}
}

func TestAdoptUnmatched(t *testing.T) {
	g := testbedVM()
	delete(g.Config, "balloon")
	delete(g.Config, "cpu")
	delete(g.Config, "agent")
	g.Config["boot"] = "order=net0;scsi0"
	g.IPSets = []map[string]string{{"name": "admins"}}
	g.Aliases = []map[string]string{{"name": "db", "cidr": "10.0.0.5"}}
	g.Config["description"] = "made by hand"
	g.Config["net0"] = "virtio=02:00:00:00:02:42,bridge=vmbr1,tag=5"
	g.HA["failback"] = "0"
	nix, unmatched := adoptData(g)
	want := []string{
		"agent: unset; quarry sets agent=0 or 1",
		"boot: order=net0;scsi0; quarry boots the root disk scsi0 first",
		"cpu: unset (Proxmox runs kvm64); quarry sets qemu64",
		"description: made by hand",
		"firewall alias db: quarry has no guest aliases",
		"firewall ipset admins: quarry has no guest ipsets",
		"ha.failback: 0",
		"net0.firewall: unset; quarry sets it on every NIC of a guest with a firewall",
		"net0.tag: 5",
	}
	if !slices.Equal(unmatched, want) {
		t.Errorf("unmatched = %q, want %q", unmatched, want)
	}
	head := "# quarry adopt quarry-pve-1/242: the live guest as quarry data.\n" +
		"# Unmatched: live keys quarry cannot express. The import plan changes or refuses them;\n" +
		"# change the guest (or accept the change) before adoption.\n" +
		"#   agent: unset; quarry sets agent=0 or 1\n"
	if len(nix) < len(head) || nix[:len(head)] != head {
		t.Errorf("adoptData() starts with\n%s\nwant\n%s", nix[:min(len(nix), len(head))], head)
	}
}

func TestAdoptUnsetSwap(t *testing.T) {
	g := testbedContainer()
	delete(g.Config, "swap")
	_, unmatched := adoptData(g)
	if want := []string{"swap: unset (Proxmox gives 512); quarry sets a number"}; !slices.Equal(unmatched, want) {
		t.Errorf("unmatched = %q, want %q", unmatched, want)
	}
}

// Proxmox backs up a container mount point only with backup=1.
func TestAdoptMountBackup(t *testing.T) {
	g := testbedContainer()
	g.Config["mp0"] = "local:241/vm-241-disk-1.raw,mp=/srv/data,size=1G"
	g.Config["mp1"] = "local:241/vm-241-disk-2.raw,mp=/srv/logs,size=1G,backup=1"
	nix, _ := adoptData(g)
	data := nix[strings.Index(nix, `"/srv/data"`):strings.Index(nix, `"/srv/logs"`)]
	if !strings.Contains(data, "backup = false;") {
		t.Errorf("mount without a backup key:\n%s\nwant backup = false", data)
	}
	if logs := nix[strings.Index(nix, `"/srv/logs"`):]; strings.Contains(logs[:strings.Index(logs, "};")], "backup") {
		t.Errorf("mount with backup=1 has a backup line:\n%s", logs)
	}
}

// Proxmox leaves out the parts of startup that are unset; quarry writes only the parts given.
func TestAdoptStartup(t *testing.T) {
	for live, want := range map[string]string{
		"order=30,up=10,down=15": "startup = {\n      order = 30;\n      up = 10;\n      down = 15;\n    };",
		"order=0":                "startup = {\n      order = 0;\n    };",
		"order=1,up=0":           "startup = {\n      order = 1;\n      up = 0;\n    };",
	} {
		g := testbedContainer()
		g.Config["startup"] = live
		nix, unmatched := adoptData(g)
		if !strings.Contains(nix, want) {
			t.Errorf("startup %s: adoptData() =\n%s\nwant it to contain\n%s", live, nix, want)
		}
		if unmatched != nil {
			t.Errorf("startup %s: unmatched = %q, want none", live, unmatched)
		}
	}
}

// quarry needs an order to write a startup block.
func TestAdoptStartupNoOrder(t *testing.T) {
	g := testbedVM()
	g.Config["startup"] = "up=10"
	nix, unmatched := adoptData(g)
	if want := []string{"startup: up=10; quarry needs an order"}; !slices.Equal(unmatched, want) {
		t.Errorf("unmatched = %q, want %q", unmatched, want)
	}
	if strings.Contains(nix, "startup = {") {
		t.Errorf("adoptData() writes a startup block without an order:\n%s", nix)
	}
}

// A VM as nixmox made them (edge-01): no cloud-init drive and no ipconfig, Proxmox's own balloon,
// EFI vars without keys, a root disk without iothread and a serial console as display.
func nixmoxVM() liveData {
	return liveData{
		Name: "edge-01", Node: "nexus", VMID: 150, Type: "qemu", Status: "running",
		Config: map[string]string{
			"agent": "1", "bios": "ovmf", "boot": "order=scsi0", "cores": "2", "cpu": "host",
			"efidisk0": "local-zfs:vm-150-disk-0,efitype=4m,pre-enrolled-keys=0,size=1M",
			"machine":  "q35", "memory": "2048", "name": "edge-01", "onboot": "1", "ostype": "l26",
			"net0":   "virtio=02:77:00:00:50:01,bridge=vmbr0",
			"scsi0":  "local-zfs:vm-150-disk-1,discard=on,serial=nixmox-os,size=24G,ssd=1",
			"scsihw": "virtio-scsi-single", "serial0": "socket", "vga": "serial0",
		},
	}
}

const nixmoxVMNix = `# quarry adopt nexus/150: the live guest as quarry data.
{
  quarry.guests.edge-01 = {
    origin = "adopted";
    kind = "vm";
    node = "nexus";
    vmid = 150;
    cores = 2;
    memoryMiB = 2048;
    balloonMiB = null;
    cpuType = "host";
    guestAgent = true;
    cloudInit = false;
    vga = "serial0";
    rootfs = {
      storage = "local-zfs";
      sizeGiB = 24;
      serial = "nixmox-os";
      ssd = true;
      iothread = false;
    };
    nics = [
      {
        bridge = "vmbr0";
        mac = "02:77:00:00:50:01";
      }
    ];
    started = true;
    startOnBoot = true;
    tags = [ ];
  };
}
`

func TestAdoptNixmoxVM(t *testing.T) {
	nix, unmatched := adoptData(nixmoxVM())
	if nix != nixmoxVMNix {
		t.Errorf("adoptData() =\n%s\nwant\n%s", nix, nixmoxVMNix)
	}
	if unmatched != nil {
		t.Errorf("unmatched = %q, want none", unmatched)
	}
}

// The parts of these keys that quarry has no option for stay unmatched.
func TestAdoptNixmoxVMUnmatched(t *testing.T) {
	g := nixmoxVM()
	g.Config["efidisk0"] = "local-zfs:vm-150-disk-0,efitype=4m,pre-enrolled-keys=1,size=1M"
	g.Config["vga"] = "std,memory=32"
	g.Config["ipconfig0"] = "ip=dhcp"
	_, unmatched := adoptData(g)
	want := []string{
		"efidisk0.pre-enrolled-keys: 1; quarry sets 0",
		"ipconfig0: ip=dhcp; quarry writes no ipconfig without a cloud-init drive",
		"vga.memory: 32",
	}
	if !slices.Equal(unmatched, want) {
		t.Errorf("unmatched = %q, want %q", unmatched, want)
	}
}

// Proxmox's balloon: 0 is the provider's default and quarry writes nothing; another floor is kept.
func TestAdoptBalloon(t *testing.T) {
	for live, want := range map[string]string{"0": "", "1024": "balloonMiB = 1024;"} {
		g := nixmoxVM()
		g.Config["balloon"] = live
		nix, _ := adoptData(g)
		if got := strings.Contains(nix, "balloonMiB"); got != (want != "") || !strings.Contains(nix, want) {
			t.Errorf("balloon %s: adoptData() =\n%s\nwant balloon line %q", live, nix, want)
		}
	}
}
