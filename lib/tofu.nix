# Turns checked quarry data into OpenTofu JSON for the bpg/proxmox provider (v0.123).
# Provider settings (endpoint, token) come from PROXMOX_VE_* environment variables.
{ lib }:
cfg:
let
  # The image only seeds a new guest; after creation, deploy-rs (or similar) owns the inside.
  # So the upload is named per guest and later image changes are ignored, not replaced.
  templateName = name: "tmpl-${name}";

  # A storage quarry creates is named through its resource, so OpenTofu creates it before the
  # guests that use it. An external storage is named as is.
  storageRef =
    id:
    let
      st = cfg.storage.${id};
    in
    if st.external then id else "\${proxmox_storage_${st.type}.${id}.id}";

  storageResource =
    id: st:
    {
      inherit id;
      inherit (st) content;
    }
    // lib.optionalAttrs (st.nodes != [ ]) { inherit (st) nodes; }
    // {
      dir = { inherit (st) path; };
      nfs = { inherit (st) server export; };
      zfspool.zfs_pool = st.pool;
    }
    .${st.type};

  templateResource = name: g: {
    node_name = g.node;
    datastore_id = storageRef g.imageStorage;
    # A VM disk image is uploaded as import content and copied into the VM's disk at creation.
    content_type = if g.kind == "lxc" then "vztmpl" else "import";
    source_file = {
      path = g.image;
      file_name = "quarry-${name}-${builtins.baseNameOf g.image}";
    };
    lifecycle.ignore_changes = [ "source_file" ];
  };

  templateId = name: "\${proxmox_virtual_environment_file.${templateName name}.id}";

  ipConfig =
    g:
    map (n: {
      ipv4 = {
        address = n.ip;
      }
      // lib.optionalAttrs (n.gateway != null) { inherit (n) gateway; };
    }) g.nics;

  # Proxmox stores keys without the newline that readFile of a .pub file keeps; an untrimmed key
  # would show as a change in every plan.
  sshKeys = g: map lib.trim g.sshKeys;

  guestResource =
    name: g: "proxmox_virtual_environment_${if g.kind == "lxc" then "container" else "vm"}.${name}";
  haId = g: "${if g.kind == "lxc" then "ct" else "vm"}:${toString g.vmid}";

  adopted = g: g.origin == "adopted";

  # bpg reads an unset balloon as 0, so the data's null keeps the live value out of the plan.
  ownBalloon = g: lib.optional (g.balloonMiB == null) "memory[0].floating";

  # Proxmox writes the keys only at creation and never shows them, so an adopted guest's keys are
  # unknown and must not plan as a change.
  createdOnly = g: lib.optional (adopted g) "initialization[0].user_account";

  # bpg reads an unset container console as its defaults on each refresh, and the data has no
  # console: the update would take it out and restart the container. An adopted one keeps its own.
  ownConsole = g: lib.optional (adopted g) "console";

  # Under HA, Proxmox moves the guest; the data's node is only where it was created.
  placement = g: lib.optional (g.ha != null) "node_name";

  # One job per target node, numbered in list order (Proxmox job IDs are VMID-number).
  replications =
    name: g:
    lib.imap0 (
      i: target:
      lib.nameValuePair "${name}-${target}" {
        id = "${toString g.vmid}-${toString i}";
        inherit target;
        type = "local";
        schedule = g.replicationSchedule;
        depends_on = [ (guestResource name g) ];
        # An HA failover to the target turns the job around; Proxmox owns the direction then.
        lifecycle.ignore_changes = lib.optional (g.ha != null) "target";
      }
    ) g.replicateTo;

  haResource = name: g: {
    resource_id = haId g;
    inherit (g.ha) state;
    depends_on = [ (guestResource name g) ];
  };

  # A renamed guest keeps its rule ID: a new ID replaces the rule, which quarry plan refuses then.
  haRuleId = name: g: "quarry-${if g.renamedFrom != null then g.renamedFrom else name}";

  haRule = name: g: {
    rule = haRuleId name g;
    type = "node-affinity";
    resources = [ "\${proxmox_haresource.${name}.resource_id}" ];
    inherit (g.ha) nodes strict;
  };

  # Blocks replacement while the guest is in the data; quarry plan guards removal.
  preventDestroy = name: !(lib.elem name cfg.retired);

  nonNull = lib.filterAttrs (_: v: v != null);

  # The provider reads an unset part as -1, its default, so an unset part is left out.
  startup =
    g:
    lib.optionalAttrs (g.startup != null) {
      startup = nonNull {
        inherit (g.startup) order;
        up_delay = g.startup.up;
        down_delay = g.startup.down;
      };
    };

  # OpenTofu resource names take letters, digits, - and _ only.
  resourceName = lib.replaceStrings [ "." "/" "@" ] [ "_" "_" "_" ];

  # Node interfaces, one resource each, named node-interface. Each reloads its node's network.
  nodeIfaces =
    kind: attrs:
    lib.listToAttrs (
      lib.concatLists (
        lib.mapAttrsToList (
          node: n:
          lib.mapAttrsToList (
            name: i:
            lib.nameValuePair (resourceName "${node}-${name}") (
              {
                node_name = node;
                inherit name;
              }
              // nonNull { inherit (i) address gateway mtu; }
              // attrs node i
            )
          ) n.network.${kind}
        ) cfg.nodes
      )
    );

  # Interfaces on a node that others may sit on, so those are made after them.
  ifaceDeps =
    node: kinds:
    lib.concatMap (
      kind:
      map (name: "proxmox_network_linux_${lib.removeSuffix "s" kind}.${resourceName "${node}-${name}"}") (
        lib.attrNames cfg.nodes.${node}.network.${kind}
      )
    ) kinds;

  sdnZone =
    id: z:
    {
      inherit id;
    }
    // lib.optionalAttrs (z.nodes != [ ]) { inherit (z) nodes; }
    // nonNull { inherit (z) mtu; }
    // lib.optionalAttrs (z.type == "vlan") { inherit (z) bridge; }
    // lib.optionalAttrs (z.type == "vxlan") { inherit (z) peers; };

  zoneAddress = id: "proxmox_sdn_zone_${cfg.sdn.zones.${id}.type}.${id}";

  sdnSubnets = lib.listToAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        vnet: v:
        lib.mapAttrsToList (
          cidr: sn:
          lib.nameValuePair (resourceName "${vnet}-${cidr}") (
            {
              vnet = "\${proxmox_sdn_vnet.${vnet}.id}";
              inherit cidr;
              inherit (sn) snat;
            }
            // nonNull { inherit (sn) gateway; }
          )
        ) v.subnets
      ) cfg.sdn.vnets
    )
  );

  # Proxmox stages SDN changes until an apply; this one runs again whenever any SDN object changes.
  sdnObjects =
    map zoneAddress (lib.attrNames cfg.sdn.zones)
    ++ map (id: "proxmox_sdn_vnet.${id}") (lib.attrNames cfg.sdn.vnets)
    ++ map (n: "proxmox_sdn_subnet.${n}") (lib.attrNames sdnSubnets);

  # A guest on a vnet waits for the SDN apply that brings the vnet up.
  sdnDeps =
    g:
    lib.optionalAttrs (lib.any (n: cfg.sdn.vnets ? ${n.bridge}) g.nics) {
      depends_on = [ "proxmox_sdn_applier.quarry" ];
    };

  fwRule =
    r:
    if r.group != null then
      { security_group = r.group; } // nonNull { inherit (r) iface comment; }
    else
      {
        type = r.direction;
        inherit (r) action;
      }
      // nonNull {
        inherit (r)
          proto
          dport
          sport
          source
          dest
          macro
          iface
          comment
          ;
      };

  # A rule can name an IP set or alias, which must exist first.
  fwObjects =
    map (n: "proxmox_virtual_environment_firewall_ipset.${n}") (lib.attrNames cfg.firewall.ipsets)
    ++ map (n: "proxmox_virtual_environment_firewall_alias.${n}") (lib.attrNames cfg.firewall.aliases);

  fwGroupDeps =
    rules:
    map (r: "proxmox_virtual_environment_cluster_firewall_security_group.${r.group}") (
      lib.filter (r: r.group != null) rules
    );

  # The guest a firewall resource belongs to, in the provider's terms.
  fwGuest =
    name: g:
    {
      node_name = g.node;
      depends_on = [ (guestResource name g) ] ++ fwObjects ++ fwGroupDeps g.firewall.rules;
    }
    // (if g.kind == "lxc" then { container_id = g.vmid; } else { vm_id = g.vmid; });

  # A VM's mounts with their slots; a mount with no slot is in slot 1 (checks.nix refuses two in one slot).
  vmMounts =
    g: lib.mapAttrsToList (_: m: m // { slot = if m.slot == null then 1 else m.slot; }) g.mounts;

  diskInterface = slot: d: "${d.bus}${toString slot}";

  # One VM disk row; the provider's own defaults stay unset so that a plain disk plans as before.
  vmDisk =
    slot: d:
    {
      interface = diskInterface slot d;
      datastore_id = storageRef d.storage;
      size = d.sizeGiB;
      discard = "on";
    }
    # QEMU has no iothread for sata.
    // lib.optionalAttrs (d.iothread && d.bus != "sata") { iothread = true; }
    // lib.optionalAttrs d.ssd { ssd = true; }
    // nonNull {
      inherit (d) serial cache;
      file_format = d.format;
    };

  withFirewall = lib.filterAttrs (_: g: g.firewall != null) cfg.guests;

  acc = cfg.access;
  roleDeps = role: lib.optional (acc.roles ? ${role}) "proxmox_virtual_environment_role.${role}";
  groupDeps = map (g: "proxmox_virtual_environment_group.${g}");
  userResource = id: "proxmox_virtual_environment_user.${resourceName id}";

  acl =
    a:
    let
      who = if a.user != null then a.user else a.group;
    in
    lib.nameValuePair (resourceName "${who}-${a.role}-${a.path}") (
      {
        inherit (a) path propagate;
        role_id = a.role;
        depends_on =
          roleDeps a.role
          ++ groupDeps (lib.optional (a.group != null) a.group)
          ++ lib.optional (a.user != null && acc.users ? ${a.user}) (userResource a.user);
      }
      // (if a.user != null then { user_id = a.user; } else { group_id = a.group; })
    );

  aptRepos = lib.listToAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        node: n:
        lib.mapAttrsToList (
          handle: enabled: lib.nameValuePair "${node}-${handle}" { inherit node handle enabled; }
        ) n.apt
      ) cfg.nodes
    )
  );

  backupJob =
    id: b:
    {
      inherit id;
      inherit (b) schedule mode compress;
      storage = storageRef b.storage;
    }
    # Left out when empty: Proxmox then reports its own default, which would plan as a change.
    // lib.optionalAttrs (nonNull b.keep != { }) {
      prune_backups = lib.mapAttrs' (k: v: lib.nameValuePair "keep-${k}" (toString v)) (nonNull b.keep);
    }
    // lib.optionalAttrs b.all { all = true; }
    // lib.optionalAttrs (b.guests != [ ]) {
      vmid = map (g: toString cfg.guests.${g}.vmid) b.guests;
      depends_on = map (g: guestResource g cfg.guests.${g}) b.guests;
    };

  container =
    name: g:
    {
      node_name = g.node;
      vm_id = g.vmid;
      inherit (g) tags unprivileged started;
      start_on_boot = g.startOnBoot;
      # A new node moves the container (restarted if it runs); without this it would be replaced.
      # A new rootfs or mount storage still replaces it (the provider cannot move container volumes),
      # which quarry plan refuses.
      migrate = true;
      # NixOS uses systemd in the container, which needs nesting.
      features.nesting = true;
      cpu.cores = g.cores;
      memory = {
        dedicated = g.memoryMiB;
        swap = g.swapMiB;
      };
      disk = {
        datastore_id = storageRef g.rootfs.storage;
        size = g.rootfs.sizeGiB;
      };
      mount_point = lib.mapAttrsToList (path: m: {
        inherit path;
        inherit (m) backup;
        volume = storageRef m.storage;
        size = "${toString m.sizeGiB}G";
      }) g.mounts;
      network_interface = map (
        n:
        {
          inherit (n) name bridge;
        }
        // lib.optionalAttrs (n.mac != null) { mac_address = n.mac; }
        // lib.optionalAttrs (n.mtu != null) { inherit (n) mtu; }
        // lib.optionalAttrs (g.firewall != null) { firewall = true; }
      ) g.nics;
      initialization = {
        hostname = name;
        ip_config = ipConfig g;
      }
      // lib.optionalAttrs (g.sshKeys != [ ]) { user_account.keys = sshKeys g; };
      lifecycle = {
        prevent_destroy = preventDestroy name;
        ignore_changes = [ "operating_system" ] ++ placement g ++ createdOnly g ++ ownConsole g;
      };
    }
    # An adopted container keeps the template and OS type it was made with.
    // lib.optionalAttrs (!adopted g) {
      operating_system = {
        template_file_id = templateId name;
        type = "nixos";
      };
    }
    // startup g
    // sdnDeps g;

  # A QEMU VM booted from the seed image with UEFI. Proxmox cloud-init sets the name, the
  # addresses and root's keys; the image's NixOS reads them (quarry.nixosModules.proxmox-vm).
  vm =
    name: g:
    {
      node_name = g.node;
      vm_id = g.vmid;
      inherit name;
      inherit (g) tags started;
      on_boot = g.startOnBoot;
      # A new node migrates the VM with its local disks; a new disk storage moves that disk.
      migrate = true;
      machine = "q35";
      bios = "ovmf";
      efi_disk = {
        datastore_id = storageRef g.rootfs.storage;
        type = "4m";
      };
      cpu = {
        inherit (g) cores;
      }
      // nonNull { type = g.cpuType; };
      memory = {
        dedicated = g.memoryMiB;
      }
      # 0 is the provider's default: no balloon device.
      // lib.optionalAttrs (g.balloonMiB != null && g.balloonMiB != 0) { floating = g.balloonMiB; };
      agent.enabled = g.guestAgent;
      rng = if g.rng then { source = "/dev/urandom"; } else null;
      operating_system.type = "l26";
      scsi_hardware = "virtio-scsi-single";
      serial_device = [ { device = "socket"; } ];
      disk = [
        (vmDisk 0 g.rootfs // lib.optionalAttrs (!adopted g) { import_from = templateId name; })
      ]
      ++ map (m: vmDisk m.slot m // { inherit (m) backup; }) (
        lib.sort (a: b: a.bus < b.bus || (a.bus == b.bus && a.slot < b.slot)) (vmMounts g)
      );
      # The provider types this as a list of objects, so every key is present; null means unset.
      network_device = map (n: {
        inherit (n) bridge mtu;
        mac_address = n.mac;
        model = "virtio";
        enabled = null;
        disconnected = false;
        # The guest's rules apply only to NICs with the firewall flag.
        firewall = g.firewall != null;
        inherit (n) queues;
        rate_limit = null;
        trunks = null;
        vlan_id = null;
      }) g.nics;
      lifecycle = {
        prevent_destroy = preventDestroy name;
        ignore_changes = [ "disk[0].import_from" ] ++ placement g ++ createdOnly g ++ ownBalloon g;
      };
    }
    // lib.optionalAttrs g.cloudInit {
      initialization = {
        datastore_id = storageRef g.rootfs.storage;
        ip_config = ipConfig g;
      }
      // lib.optionalAttrs (g.sshKeys != [ ]) {
        user_account = {
          username = g.cloudInitUser;
          keys = sshKeys g;
        };
      };
    }
    // lib.optionalAttrs (g.vga != null) { vga.type = g.vga; }
    # Proxmox boots scsi0 when nothing else is named.
    // lib.optionalAttrs (g.rootfs.bus != "scsi") { boot_order = [ (diskInterface 0 g.rootfs) ]; }
    // startup g
    // sdnDeps g;

  withHa = lib.filterAttrs (_: g: g.ha != null) cfg.guests;

  # An adopted guest and each object around it that the data names, in the provider's import IDs.
  # Each must exist: OpenTofu refuses to import an object that is not there.
  adoptImports =
    name: g:
    let
      on = "${g.node}/${toString g.vmid}";
      fwId = "${if g.kind == "lxc" then "container" else "vm"}/${on}";
      to = type: id: {
        to = "${type}.${name}";
        inherit id;
      };
    in
    [
      {
        to = guestResource name g;
        id = on;
      }
    ]
    ++ lib.optional (g.pool != null) (to "proxmox_pool_membership" "${g.pool}/vm/${toString g.vmid}")
    ++ lib.optionals (g.firewall != null) (
      [ (to "proxmox_virtual_environment_firewall_options" fwId) ]
      ++ lib.optional (g.firewall.rules != [ ]) (to "proxmox_virtual_environment_firewall_rules" fwId)
    )
    ++ lib.optionals (g.ha != null) (
      [ (to "proxmox_haresource" (haId g)) ]
      ++ lib.optional (g.ha.nodes != { }) (to "proxmox_harule" (haRuleId name g))
    )
    ++ map (r: {
      to = "proxmox_replication.${r.name}";
      inherit (r.value) id;
    }) (replications name g);

  # A renamed guest is in the state already, under its old name: it moves, it is not imported.
  imports = lib.concatLists (
    lib.mapAttrsToList adoptImports (
      lib.filterAttrs (_: g: adopted g && g.renamedFrom == null) cfg.guests
    )
  );

  # The address of each resource that is named after the guest, for its name in the data or its old one.
  guestAddresses =
    name: g:
    [ (guestResource name g) ]
    ++ lib.optional (!adopted g) "proxmox_virtual_environment_file.${templateName name}"
    ++ lib.optional (g.pool != null) "proxmox_pool_membership.${name}"
    ++ lib.optionals (g.firewall != null) (
      [ "proxmox_virtual_environment_firewall_options.${name}" ]
      ++ lib.optional (g.firewall.rules != [ ]) "proxmox_virtual_environment_firewall_rules.${name}"
    )
    ++ map (r: "proxmox_replication.${r.name}") (replications name g)
    ++ lib.optionals (g.ha != null) (
      [ "proxmox_haresource.${name}" ] ++ lib.optional (g.ha.nodes != { }) "proxmox_harule.${name}"
    );

  # Each address of a renamed guest, old and new, with the guest's name: quarry plan's guard.
  renamedGuests = lib.filterAttrs (_: g: g.renamedFrom != null) cfg.guests;
  moved = lib.concatLists (
    lib.mapAttrsToList (
      name: g:
      lib.zipListsWith (from: to: { inherit from to; }) (guestAddresses g.renamedFrom g) (
        guestAddresses name g
      )
    ) renamedGuests
  );
  renamedAddresses = lib.listToAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        name: g: map (a: lib.nameValuePair a name) (guestAddresses g.renamedFrom g ++ guestAddresses name g)
      ) renamedGuests
    )
  );
  ofKind = kind: lib.filterAttrs (_: g: g.kind == kind) cfg.guests;

  created = lib.filterAttrs (_: st: !st.external) cfg.storage;
  ofType = type: lib.mapAttrs storageResource (lib.filterAttrs (_: st: st.type == type) created);

  zonesOf = type: lib.mapAttrs sdnZone (lib.filterAttrs (_: z: z.type == type) cfg.sdn.zones);

  resources = lib.filterAttrs (_: v: v != { }) {
    proxmox_network_linux_bond = nodeIfaces "bonds" (
      _: b: {
        inherit (b) slaves;
        bond_mode = b.mode;
      }
    );
    proxmox_network_linux_bridge = nodeIfaces "bridges" (
      node: b:
      {
        inherit (b) ports;
        vlan_aware = b.vlanAware;
      }
      // lib.optionalAttrs (ifaceDeps node [ "bonds" ] != [ ]) {
        depends_on = ifaceDeps node [ "bonds" ];
      }
    );
    proxmox_network_linux_vlan = nodeIfaces "vlans" (
      node: v:
      {
        inherit (v) interface;
        vlan = v.tag;
      }
      //
        lib.optionalAttrs
          (
            ifaceDeps node [
              "bonds"
              "bridges"
            ] != [ ]
          )
          {
            depends_on = ifaceDeps node [
              "bonds"
              "bridges"
            ];
          }
    );
    proxmox_backup_job = lib.mapAttrs backupJob cfg.backups;
    proxmox_virtual_environment_dns = lib.mapAttrs (node: n: {
      node_name = node;
      inherit (n.dns) domain servers;
    }) (lib.filterAttrs (_: n: n.dns != null) cfg.nodes);
    proxmox_virtual_environment_time = lib.mapAttrs (node: n: {
      node_name = node;
      time_zone = n.timeZone;
    }) (lib.filterAttrs (_: n: n.timeZone != null) cfg.nodes);
    proxmox_virtual_environment_hosts = lib.mapAttrs (node: n: {
      node_name = node;
      entry = lib.mapAttrsToList (address: hostnames: { inherit address hostnames; }) n.hosts;
    }) (lib.filterAttrs (_: n: n.hosts != null) cfg.nodes);
    proxmox_apt_standard_repository = lib.mapAttrs (_: r: {
      inherit (r) node handle;
    }) aptRepos;
    # The standard repository resource adds the line; this one turns it on or off.
    proxmox_apt_repository = lib.mapAttrs (name: r: {
      inherit (r) node enabled;
      file_path = "\${proxmox_apt_standard_repository.${name}.file_path}";
      index = "\${proxmox_apt_standard_repository.${name}.index}";
    }) aptRepos;
    proxmox_virtual_environment_role = lib.mapAttrs (id: privileges: {
      role_id = id;
      inherit privileges;
    }) acc.roles;
    proxmox_virtual_environment_group = lib.mapAttrs (
      id: g: { group_id = id; } // nonNull { inherit (g) comment; }
    ) acc.groups;
    proxmox_virtual_environment_user = lib.mapAttrs' (
      id: u:
      lib.nameValuePair (resourceName id) (
        {
          user_id = id;
          inherit (u) groups;
          enabled = u.enable;
          depends_on = groupDeps u.groups;
        }
        // nonNull { inherit (u) comment email; }
      )
    ) acc.users;
    proxmox_acl = lib.listToAttrs (map acl acc.acls);
    proxmox_virtual_environment_pool = lib.mapAttrs (
      id: p: { pool_id = id; } // nonNull { inherit (p) comment; }
    ) acc.pools;
    proxmox_pool_membership = lib.mapAttrs (name: g: {
      pool_id = "\${proxmox_virtual_environment_pool.${g.pool}.id}";
      vm_id = g.vmid;
      depends_on = [ (guestResource name g) ];
    }) (lib.filterAttrs (_: g: g.pool != null) cfg.guests);
    proxmox_virtual_environment_cluster_firewall = lib.optionalAttrs (cfg.firewall.enable != null) {
      quarry = {
        enabled = cfg.firewall.enable;
        input_policy = cfg.firewall.inputPolicy;
        output_policy = cfg.firewall.outputPolicy;
      };
    };
    proxmox_virtual_environment_firewall_alias = lib.mapAttrs (name: cidr: {
      inherit name cidr;
    }) cfg.firewall.aliases;
    proxmox_virtual_environment_firewall_ipset = lib.mapAttrs (name: cidrs: {
      inherit name;
      cidr = map (c: { name = c; }) cidrs;
    }) cfg.firewall.ipsets;
    proxmox_virtual_environment_cluster_firewall_security_group = lib.mapAttrs (name: rules: {
      inherit name;
      rule = map fwRule rules;
      depends_on = fwObjects;
    }) cfg.firewall.groups;
    proxmox_virtual_environment_firewall_rules =
      lib.mapAttrs (
        name: g:
        fwGuest name g
        // {
          rule = map fwRule g.firewall.rules;
        }
      ) (lib.filterAttrs (_: g: g.firewall.rules != [ ]) withFirewall)
      // lib.optionalAttrs (cfg.firewall.rules != [ ]) {
        quarry-cluster = {
          rule = map fwRule cfg.firewall.rules;
          depends_on = fwObjects ++ fwGroupDeps cfg.firewall.rules;
        };
      }
      // lib.mapAttrs' (
        node: n:
        lib.nameValuePair "quarry-node-${node}" {
          node_name = node;
          rule = map fwRule n.firewall.rules;
          depends_on = fwObjects ++ fwGroupDeps n.firewall.rules;
        }
      ) (lib.filterAttrs (_: n: n.firewall != null && n.firewall.rules != [ ]) cfg.nodes);
    proxmox_node_firewall = lib.mapAttrs (node: n: {
      node_name = node;
      enabled = n.firewall.enable;
    }) (lib.filterAttrs (_: n: n.firewall != null) cfg.nodes);
    proxmox_virtual_environment_firewall_options = lib.mapAttrs (
      name: g:
      fwGuest name g
      // {
        enabled = true;
        input_policy = g.firewall.inputPolicy;
        output_policy = g.firewall.outputPolicy;
      }
    ) withFirewall;
    proxmox_sdn_zone_simple = zonesOf "simple";
    proxmox_sdn_zone_vlan = zonesOf "vlan";
    proxmox_sdn_zone_vxlan = zonesOf "vxlan";
    proxmox_sdn_vnet = lib.mapAttrs (
      id: v:
      {
        inherit id;
        zone = "\${${zoneAddress v.zone}.id}";
        vlan_aware = v.vlanAware;
      }
      // nonNull { inherit (v) tag; }
    ) cfg.sdn.vnets;
    proxmox_sdn_subnet = sdnSubnets;
    proxmox_sdn_applier = lib.optionalAttrs (sdnObjects != [ ]) {
      quarry = {
        depends_on = sdnObjects;
        lifecycle.replace_triggered_by = sdnObjects;
      };
    };
    proxmox_storage_directory = ofType "dir";
    proxmox_storage_nfs = ofType "nfs";
    proxmox_storage_zfspool = ofType "zfspool";
    proxmox_virtual_environment_file = lib.mapAttrs' (
      name: g: lib.nameValuePair (templateName name) (templateResource name g)
    ) (lib.filterAttrs (_: g: !adopted g) cfg.guests);
    proxmox_virtual_environment_container = lib.mapAttrs container (ofKind "lxc");
    proxmox_virtual_environment_vm = lib.mapAttrs vm (ofKind "vm");
    proxmox_replication = lib.listToAttrs (
      lib.concatLists (lib.mapAttrsToList replications cfg.guests)
    );
    proxmox_haresource = lib.mapAttrs haResource withHa;
    proxmox_harule = lib.mapAttrs haRule (lib.filterAttrs (_: g: g.ha.nodes != { }) withHa);
  };
in
{
  terraform.required_providers.proxmox = {
    source = "registry.opentofu.org/bpg/proxmox";
    version = "0.123.1";
  };
  provider.proxmox = { };
  # Not used by OpenTofu: quarry plan reads these. quarry_retired: the guests it may destroy;
  # quarry_renamed: the resources of renamed guests, which it must not destroy or replace.
  locals = {
    quarry_retired = cfg.retired;
  }
  // lib.optionalAttrs (renamedAddresses != { }) { quarry_renamed = renamedAddresses; };
}
# OpenTofu rejects an empty resource block, so it is left out when there is nothing to manage.
// lib.optionalAttrs (resources != { }) { resource = resources; }
// lib.optionalAttrs (imports != [ ]) { import = imports; }
// lib.optionalAttrs (moved != [ ]) { inherit moved; }
