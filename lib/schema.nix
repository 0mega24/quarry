# The data a consumer writes: cluster nodes and the guests on them.
{ lib, ... }:
let
  inherit (lib) mkOption types;

  # "dhcp" or a.b.c.d/prefix. Wrong values fail here, naming the option path.
  ipType =
    types.addCheck types.str (
      s: s == "dhcp" || builtins.match "([0-9]{1,3}\\.){3}[0-9]{1,3}/[0-9]{1,2}" s != null
    )
    // {
      description = ''"dhcp" or an IPv4 address with a prefix'';
    };

  nic = types.submodule {
    options = {
      name = mkOption {
        type = types.str;
        default = "eth0";
        description = "Interface name inside the guest.";
      };
      bridge = mkOption {
        type = types.str;
        description = "Bridge or SDN vnet on the node.";
      };
      mac = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Fixed MAC address; null lets Proxmox pick one.";
      };
      ip = mkOption {
        type = ipType;
        description = ''"dhcp" or an IPv4 address with a prefix, such as 10.0.0.5/24.'';
      };
      gateway = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "IPv4 gateway for a static address.";
      };
      mtu = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        description = "MTU; null uses the bridge's.";
      };
    };
  };

  storage = types.submodule {
    options = {
      type = mkOption {
        type = types.enum [
          "dir"
          "nfs"
          "zfspool"
        ];
        description = "Proxmox storage type.";
      };
      external = mkOption {
        type = types.bool;
        default = false;
        description = ''
          The storage exists outside quarry (such as the built-in local): guests are checked
          against it, but quarry never creates or changes it.
        '';
      };
      content = mkOption {
        type = types.listOf (
          types.enum [
            "images"
            "rootdir"
            "vztmpl"
            "import"
            "iso"
            "backup"
            "snippets"
          ]
        );
        description = ''
          What the storage may hold. A container needs rootdir for its disks and vztmpl for its
          seed; a VM needs images for its disks and import for its seed.
        '';
      };
      nodes = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Nodes that have the storage; empty means every node.";
      };
      path = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Folder on each node (dir).";
      };
      server = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "NFS server address (nfs).";
      };
      export = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "NFS export path (nfs).";
      };
      pool = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "ZFS pool or dataset, the same name on each node (zfspool).";
      };
    };
  };

  guest = types.submodule {
    options = {
      kind = mkOption {
        type = types.enum [
          "lxc"
          "vm"
        ];
        description = "Guest type: a container or a QEMU virtual machine.";
      };
      node = mkOption {
        type = types.str;
        description = "The node that runs the guest; must be in quarry.nodes.";
      };
      vmid = mkOption {
        type = types.ints.between 100 999999999;
        description = "Proxmox VMID, unique in the cluster.";
      };
      cores = mkOption {
        type = types.ints.positive;
        default = 1;
        description = "CPU cores.";
      };
      memoryMiB = mkOption {
        type = types.ints.positive;
        default = 512;
        description = "Memory in MiB.";
      };
      swapMiB = mkOption {
        type = types.ints.unsigned;
        default = 0;
        description = "Swap in MiB (lxc only).";
      };
      rootfs = {
        storage = mkOption {
          type = types.str;
          description = "Proxmox storage ID for the root file system.";
        };
        sizeGiB = mkOption {
          type = types.ints.positive;
          description = "Root file system size in GiB. For a VM, at least the seed image's virtual size.";
        };
      };
      nics = mkOption {
        type = types.listOf nic;
        default = [ ];
        description = "Network interfaces, in order.";
      };
      mounts = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              storage = mkOption {
                type = types.str;
                description = "Proxmox storage ID for a new volume.";
              };
              sizeGiB = mkOption {
                type = types.ints.positive;
                description = "Volume size in GiB.";
              };
              backup = mkOption {
                type = types.bool;
                default = true;
                description = "Include the volume in backups.";
              };
            };
          }
        );
        default = { };
        description = ''
          Data volumes by absolute path inside the guest. A container mounts them itself. A VM gets
          one more disk each, in path order, as scsi1, scsi2 and so on; its NixOS config mounts
          them, for example by /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1.
        '';
      };
      image = mkOption {
        type = types.str;
        description = ''
          The seed image, used only to create the guest: a NixOS proxmox-lxc tarball for a
          container, a qcow2 disk image for a VM (see quarry.nixosModules.proxmox-vm).
        '';
      };
      imageStorage = mkOption {
        type = types.str;
        default = "local";
        description = "Storage for the uploaded seed image (needs vztmpl content for lxc, import for vm).";
      };
      sshKeys = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Public keys for root, written at creation.";
      };
      unprivileged = mkOption {
        type = types.bool;
        default = true;
        description = "Run as an unprivileged container (lxc only).";
      };
      started = mkOption {
        type = types.bool;
        default = true;
        description = "Keep the guest running.";
      };
      startOnBoot = mkOption {
        type = types.bool;
        default = true;
        description = "Start the guest when its node boots.";
      };
      tags = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Proxmox tags.";
      };
      replicateTo = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Nodes that get a ZFS copy of every disk of the guest, one replication job each.";
      };
      replicationSchedule = mkOption {
        type = types.str;
        default = "*/15";
        description = "When the replication jobs run (Proxmox calendar event).";
      };
      ha = mkOption {
        type = types.nullOr (
          types.submodule {
            options = {
              state = mkOption {
                type = types.enum [
                  "started"
                  "stopped"
                  "disabled"
                  "ignored"
                ];
                default = "started";
                description = "The state the HA manager keeps the guest in.";
              };
              nodes = mkOption {
                type = types.attrsOf types.int;
                default = { };
                description = "Nodes the guest prefers, with a priority each (higher first). Empty: any node.";
              };
              strict = mkOption {
                type = types.bool;
                default = false;
                description = "Run the guest only on the nodes in `nodes`.";
              };
            };
          }
        );
        default = null;
        description = ''
          Put the guest under the HA manager. Proxmox then owns where it runs: `node` is only where
          it is created, and `ha.nodes` says where it should run.
        '';
      };
    };
  };
in
{
  options.quarry = {
    nodes = mkOption {
      type = types.attrsOf (types.submodule { });
      default = { };
      description = "Cluster nodes by name. Node settings come in M3.";
    };
    storage = mkOption {
      type = types.attrsOf storage;
      default = { };
      description = "Storage by Proxmox storage ID. Every storage a guest names must be here.";
    };
    guests = mkOption {
      type = types.attrsOf guest;
      default = { };
      description = "Guests by name; the name is the host name.";
    };
    retired = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = ''
        Guests that may be destroyed. quarry plan refuses to delete or replace a guest that is not
        listed here, so removing a guest from `guests` alone never destroys it.
      '';
    };
  };
}
