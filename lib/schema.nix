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

  # How a VM disk shows to the guest; the same for rootfs and each mount. VM only.
  diskOptions = {
    bus = mkOption {
      type = types.enum [
        "scsi"
        "virtio"
        "sata"
      ];
      default = "scsi";
      description = "VM only: the disk's bus. With its slot it names the disk: virtio1, scsi2.";
    };
    serial = mkOption {
      type = types.nullOr (
        types.addCheck types.str (s: builtins.match "[A-Za-z0-9_-]{1,20}" s != null)
        // {
          description = "string of at most 20 letters, digits, _ or -";
        }
      );
      default = null;
      example = "data";
      description = "VM only: the serial the guest sees, such as /dev/disk/by-id/virtio-<serial>.";
    };
    format = mkOption {
      type = types.nullOr (
        types.enum [
          "raw"
          "qcow2"
        ]
      );
      default = null;
      description = "VM only: the image format on file based storage (dir, nfs); null: the provider's.";
    };
    cache = mkOption {
      type = types.nullOr (
        types.enum [
          "none"
          "writethrough"
          "writeback"
          "directsync"
          "unsafe"
        ]
      );
      default = null;
      description = "VM only: the QEMU cache mode; null: Proxmox's (none).";
    };
    ssd = mkOption {
      type = types.bool;
      default = false;
      description = "VM only: show the disk as an SSD (not on virtio).";
    };
    iothread = mkOption {
      type = types.bool;
      default = true;
      description = "VM only: give the disk its own IO thread. QEMU has none for sata.";
    };
  };

  # Settings every node interface has; null leaves them unset.
  ifaceOptions = {
    address = mkOption {
      type = types.nullOr ipType;
      default = null;
      description = "IPv4 address with a prefix.";
    };
    gateway = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Default gateway.";
    };
    mtu = mkOption {
      type = types.nullOr types.ints.positive;
      default = null;
      description = "MTU.";
    };
  };

  # Interfaces quarry creates on a node. Interfaces it does not name (vmbr0, the NICs) stay as they are.
  nodeNetwork = types.submodule {
    options = {
      bridges = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = ifaceOptions // {
              ports = mkOption {
                type = types.listOf types.str;
                default = [ ];
                description = "Interfaces in the bridge.";
              };
              vlanAware = mkOption {
                type = types.bool;
                default = false;
                description = "Pass VLAN tags through the bridge.";
              };
            };
          }
        );
        default = { };
        description = "Linux bridges by name.";
      };
      bonds = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = ifaceOptions // {
              slaves = mkOption {
                type = types.listOf types.str;
                description = "Member interfaces.";
              };
              mode = mkOption {
                type = types.enum [
                  "balance-rr"
                  "active-backup"
                  "balance-xor"
                  "broadcast"
                  "802.3ad"
                  "balance-tlb"
                  "balance-alb"
                ];
                default = "active-backup";
                description = "Bonding mode.";
              };
            };
          }
        );
        default = { };
        description = "Linux bonds by name.";
      };
      vlans = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = ifaceOptions // {
              interface = mkOption {
                type = types.str;
                description = "The interface that carries the VLAN.";
              };
              tag = mkOption {
                type = types.ints.between 1 4094;
                description = "VLAN ID.";
              };
            };
          }
        );
        default = { };
        description = "Linux VLAN interfaces by name.";
      };
    };
  };

  node = types.submodule {
    options = {
      network = mkOption {
        type = nodeNetwork;
        default = { };
        description = "Node interfaces quarry manages.";
      };
      dns = mkOption {
        type = types.nullOr (
          types.submodule {
            options = {
              domain = mkOption {
                type = types.str;
                description = "Search domain.";
              };
              servers = mkOption {
                type = types.listOf types.str;
                default = [ ];
                description = "Name servers, at most 3.";
              };
            };
          }
        );
        default = null;
        description = "The node's resolver; null leaves it alone.";
      };
      timeZone = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "Europe/Berlin";
        description = "The node's time zone; null leaves it alone.";
      };
      hosts = mkOption {
        type = types.nullOr (types.attrsOf (types.listOf types.str));
        default = null;
        description = "The whole /etc/hosts, address to names; null leaves it alone. It must name the node.";
      };
      firewall = mkOption {
        type = types.nullOr (
          types.submodule {
            options = {
              enable = mkOption {
                type = types.bool;
                default = true;
                description = "Apply the node's rules; the cluster policies still decide the rest.";
              };
              rules = mkOption {
                type = types.listOf firewallRule;
                default = [ ];
                description = "Node rules, first match wins.";
              };
            };
          }
        );
        default = null;
        description = "The node's own firewall; null leaves it alone.";
      };
      apt = mkOption {
        type = types.attrsOf types.bool;
        default = { };
        example = {
          no-subscription = true;
          enterprise = false;
        };
        description = "Standard Proxmox apt repositories by handle: added and on, or off.";
      };
    };
  };

  sdnZone = types.submodule {
    options = {
      type = mkOption {
        type = types.enum [
          "simple"
          "vlan"
          "vxlan"
        ];
        description = "simple: on one node; vlan: tags on a bridge each node has; vxlan: a tunnel between peers.";
      };
      bridge = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "The bridge on each node that carries the tags (vlan).";
      };
      peers = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Node addresses that make the tunnel (vxlan).";
      };
      mtu = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        description = "MTU of the zone's vnets (vxlan: 50 less than the underlay).";
      };
      nodes = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Nodes that have the zone; empty means every node.";
      };
    };
  };

  sdnVnet = types.submodule {
    options = {
      zone = mkOption {
        type = types.str;
        description = "The zone the vnet is in.";
      };
      tag = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        description = "VLAN ID (vlan zone) or VNI (vxlan zone).";
      };
      vlanAware = mkOption {
        type = types.bool;
        default = false;
        description = "Let guests tag their own traffic.";
      };
      subnets = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              gateway = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "Gateway address in the subnet.";
              };
              snat = mkOption {
                type = types.bool;
                default = false;
                description = "Masquerade traffic out of the subnet.";
              };
            };
          }
        );
        default = { };
        description = "Subnets by CIDR.";
      };
    };
  };

  policy = types.enum [
    "ACCEPT"
    "DROP"
    "REJECT"
  ];

  # One firewall rule, in Proxmox's terms. A rule with a group takes that security group's rules.
  firewallRule = types.submodule {
    options =
      lib.mapAttrs
        (
          _: description:
          mkOption {
            type = types.nullOr types.str;
            default = null;
            inherit description;
          }
        )
        {
          proto = "IP protocol, such as tcp, udp or icmp.";
          dport = "Destination port: a number, a range (80:85) or a list (80,443).";
          sport = "Source port: a number, a range (80:85) or a list (80,443).";
          source = "Source address or network; +name is an IP set, a bare name an alias.";
          dest = "Destination address or network; +name is an IP set, a bare name an alias.";
          macro = "A Proxmox firewall macro, such as SSH or HTTP, in place of proto and dport.";
          iface = "The interface the rule matches, such as net0 on a guest.";
          comment = "Shown in the web UI.";
        }
      // {
        action = mkOption {
          type = types.nullOr policy;
          default = null;
          description = "What a match does; not with group.";
        };
        group = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "A security group from quarry.firewall.groups.";
        };
        direction = mkOption {
          type = types.enum [
            "in"
            "out"
          ];
          default = "in";
          description = "Traffic the rule matches.";
        };
      };
  };

  backup = types.submodule {
    options = {
      storage = mkOption {
        type = types.str;
        description = "Storage the archives go to; it must allow backup content.";
      };
      schedule = mkOption {
        type = types.str;
        default = "02:00";
        description = "When the job runs (Proxmox calendar event).";
      };
      guests = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Guests by name.";
      };
      all = mkOption {
        type = types.bool;
        default = false;
        description = "Back up every guest in the cluster, also those quarry does not manage.";
      };
      mode = mkOption {
        type = types.enum [
          "snapshot"
          "suspend"
          "stop"
        ];
        default = "snapshot";
        description = "How a running guest is backed up.";
      };
      compress = mkOption {
        type = types.enum [
          "zstd"
          "lzo"
          "gzip"
          "0"
        ];
        default = "zstd";
        description = "Archive compression (0: none).";
      };
      keep = lib.genAttrs [ "last" "hourly" "daily" "weekly" "monthly" "yearly" ] (
        k:
        mkOption {
          type = types.nullOr types.ints.positive;
          default = null;
          description = "Archives to keep: ${k}.";
        }
      );
    };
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
        type = types.nullOr ipType;
        default = null;
        description = ''
          "dhcp" or an IPv4 address with a prefix, such as 10.0.0.5/24. Needed for a container and a
          VM with cloud-init; null for a VM without, which sets its own address.
        '';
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
      queues = mkOption {
        type = types.nullOr (types.ints.between 1 64);
        default = null;
        example = 2;
        description = ''
          VM only: virtio-net queues, so more than one vCPU handles the NIC's packets (a router or a
          busy server: the vCPU count). Null: one queue.
        '';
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

  guest = types.submodule (
    { config, ... }:
    {
      options = {
        origin = mkOption {
          type = types.enum [
            "quarry"
            "adopted"
          ];
          default = "quarry";
          description = ''
            Who made the guest. `quarry`: quarry creates it from `image`. `adopted`: it exists already
            (made by hand or by another tool): quarry imports it and its pool, firewall, HA and
            replication objects instead of creating them, with no seed image. Each of these must
            exist as the data says. `quarry adopt` writes such data from the live guest.
          '';
        };
        renamedFrom = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = ''
            The guest's old name, while a rename is applied. quarry moves the guest and each object
            named after it (seed file, pool, firewall, HA, replication) in the state from the old name
            to the new one, so the plan updates them in place, and quarry plan refuses a plan that
            would destroy or replace any of them. Remove it once a plan with it shows no change.
          '';
        };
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
        cpuType = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "host";
          description = "VM only: the QEMU CPU type; `host` passes the node's CPU through for nested KVM. Null: the Proxmox default.";
        };
        guestAgent = mkOption {
          type = types.bool;
          default = true;
          description = ''
            VM only: the image runs qemu-guest-agent. Set false for an image without it, or the apply
            waits for the agent until it times out.
          '';
        };
        rng = mkOption {
          type = types.bool;
          default = true;
          description = "VM only: a virtio-rng device fed from the node's /dev/urandom (entropy at boot).";
        };
        memoryMiB = mkOption {
          type = types.ints.positive;
          default = 512;
          description = "Memory in MiB.";
        };
        balloonMiB = mkOption {
          type = types.nullOr types.ints.unsigned;
          default = 0;
          description = ''
            VM only: the least memory the balloon device leaves the guest. 0: no balloon device.
            null: quarry leaves the balloon as Proxmox has it (an adopted VM with an unset balloon).
            The provider writes the state's value with each memory change.
          '';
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
        }
        // diskOptions;
        nics = mkOption {
          type = types.listOf nic;
          default = [ ];
          description = "Network interfaces, in order.";
        };
        mounts = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = diskOptions // {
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
                slot = mkOption {
                  type = types.nullOr (types.ints.between 1 30);
                  default = null;
                  description = ''
                    VM only: the disk number on its bus (1 is scsi1; rootfs is 0). Needed when a VM has
                    more than one mount, so that a new mount never takes another's number; one mount
                    alone is slot 1. The bus limits it: sata 0-5, virtio 0-15, scsi 0-30.
                  '';
                };
              };
            }
          );
          default = { };
          description = ''
            Data volumes by absolute path inside the guest. A container mounts them itself. A VM gets
            one more disk each, <bus><slot>; its NixOS config mounts them, for example by
            /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1, or by serial on virtio:
            /dev/disk/by-id/virtio-<serial>.
          '';
        };
        image = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = ''
            The seed image, used only to create the guest: a NixOS proxmox-lxc tarball for a
            container, a qcow2 disk image for a VM (see quarry.nixosModules.proxmox-vm). Needed
            unless origin is `adopted`.
          '';
        };
        adopt = mkOption {
          type = types.nullOr types.bool;
          default = null;
          description = "Deprecated: use origin. true is origin = \"adopted\", false origin = \"quarry\".";
        };
        imageStorage = mkOption {
          type = types.str;
          default = "local";
          description = "Storage for the uploaded seed image (needs vztmpl content for lxc, import for vm).";
        };
        sshKeys = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Public keys for root (a VM: for cloudInitUser), written at creation.";
        };
        cloudInit = mkOption {
          type = types.bool;
          default = true;
          description = ''
            VM only: give the VM a cloud-init drive that sets its name, addresses and sshKeys. false
            (an adopted VM without the drive): no drive, and the NICs have no ip.
          '';
        };
        vga = mkOption {
          type = types.nullOr (
            types.enum [
              "std"
              "serial0"
              "serial1"
              "serial2"
              "serial3"
              "virtio"
              "qxl"
              "none"
            ]
          );
          default = null;
          example = "serial0";
          description = "VM only: the display; serial0 shows the serial console. null: Proxmox's (std).";
        };
        cloudInitUser = mkOption {
          type = types.str;
          default = "root";
          description = "VM only: the user cloud-init gives sshKeys, for example debian for a Debian cloud image.";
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
        startup = mkOption {
          type = types.nullOr (
            types.submodule {
              options = {
                order = mkOption {
                  type = types.ints.unsigned;
                  description = "Boot order: the node starts lower orders first and stops them last.";
                };
                up = mkOption {
                  type = types.nullOr types.ints.unsigned;
                  default = null;
                  description = "Seconds the node waits after this guest starts before it starts the next.";
                };
                down = mkOption {
                  type = types.nullOr types.ints.unsigned;
                  default = null;
                  description = "Seconds the node waits for this guest to shut down before it stops it.";
                };
              };
            }
          );
          default = null;
          description = "The guest's place in the node's boot order (Proxmox startup); null: no order.";
        };
        tags = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Proxmox tags.";
        };
        pool = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "A pool from quarry.access.pools that the guest is in.";
        };
        firewall = mkOption {
          type = types.nullOr (
            types.submodule {
              options = {
                inputPolicy = mkOption {
                  type = policy;
                  default = "DROP";
                  description = "What happens to incoming traffic no rule matches.";
                };
                outputPolicy = mkOption {
                  type = policy;
                  default = "ACCEPT";
                  description = "What happens to outgoing traffic no rule matches.";
                };
                rules = mkOption {
                  type = types.listOf firewallRule;
                  default = [ ];
                  description = "Rules, first match wins.";
                };
              };
            }
          );
          default = null;
          description = "The guest's own firewall; it works only while the cluster firewall is on.";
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
      # shortcut: adopt stays one release for data written before origin; remove it after that.
      config.origin = lib.mkIf (config.adopt != null) (
        lib.mkDefault (
          let
            origin = if config.adopt then "adopted" else "quarry";
          in
          lib.warn "quarry: guest option adopt is deprecated; use origin = \"${origin}\"" origin
        )
      );
    }
  );
in
{
  options.quarry = {
    nodes = mkOption {
      type = types.attrsOf node;
      default = { };
      description = "Cluster nodes by name.";
    };
    access = {
      roles = mkOption {
        type = types.attrsOf (types.listOf types.str);
        default = { };
        description = "Roles by ID, each a list of privileges (VM.Audit, Datastore.Allocate, ...).";
      };
      groups = mkOption {
        type = types.attrsOf (
          types.submodule {
            options.comment = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Shown in the web UI.";
            };
          }
        );
        default = { };
        description = "User groups by ID.";
      };
      users = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              groups = mkOption {
                type = types.listOf types.str;
                default = [ ];
                description = "Groups from quarry.access.groups.";
              };
              comment = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "Shown in the web UI.";
              };
              email = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "Email address.";
              };
              enable = mkOption {
                type = types.bool;
                default = true;
                description = "Allow the user to log in.";
              };
            };
          }
        );
        default = { };
        description = "Users by ID (name@realm). No passwords: users log in through their realm.";
      };
      acls = mkOption {
        type = types.listOf (
          types.submodule {
            options = {
              path = mkOption {
                type = types.str;
                description = "What the role applies to: /, /vms/201, /pool/web, /storage/local, ...";
              };
              role = mkOption {
                type = types.str;
                description = "A built-in role or one from quarry.access.roles.";
              };
              user = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "The user it is for; set user or group, not both.";
              };
              group = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "The group it is for, from quarry.access.groups; set user or group, not both.";
              };
              propagate = mkOption {
                type = types.bool;
                default = true;
                description = "Apply to everything below the path too.";
              };
            };
          }
        );
        default = [ ];
        description = "Who has which role where.";
      };
      pools = mkOption {
        type = types.attrsOf (
          types.submodule {
            options.comment = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Shown in the web UI.";
            };
          }
        );
        default = { };
        description = "Resource pools by ID; a guest names one with pool.";
      };
    };
    firewall = {
      enable = mkOption {
        type = types.nullOr types.bool;
        default = null;
        description = "The cluster firewall switch; null leaves it and the policies as they are.";
      };
      inputPolicy = mkOption {
        type = policy;
        default = "DROP";
        description = "Cluster policy for incoming traffic to the nodes.";
      };
      outputPolicy = mkOption {
        type = policy;
        default = "ACCEPT";
        description = "Cluster policy for outgoing traffic from the nodes.";
      };
      aliases = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Names for an address or network.";
      };
      ipsets = mkOption {
        type = types.attrsOf (types.listOf types.str);
        default = { };
        description = "Named lists of addresses and networks; a rule names one as +name.";
      };
      groups = mkOption {
        type = types.attrsOf (types.listOf firewallRule);
        default = { };
        description = "Security groups: rules that guests take with a group rule.";
      };
      rules = mkOption {
        type = types.listOf firewallRule;
        default = [ ];
        description = "Cluster rules (traffic to the nodes).";
      };
    };
    backups = mkOption {
      type = types.attrsOf backup;
      default = { };
      description = "Backup jobs by ID.";
    };
    sdn = {
      zones = mkOption {
        type = types.attrsOf sdnZone;
        default = { };
        description = "SDN zones by ID (at most 8 characters).";
      };
      vnets = mkOption {
        type = types.attrsOf sdnVnet;
        default = { };
        description = "SDN vnets by ID (at most 8 characters). A guest NIC names one as its bridge.";
      };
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
