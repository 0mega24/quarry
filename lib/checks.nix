# Rules across guests that option types cannot express. Each error names the guest and the field.
{ lib }:
cfg:
let
  guests = lib.mapAttrsToList (name: g: g // { inherit name; }) cfg.guests;

  # For values that must be unique: an error for every guest after the first that uses a value.
  duplicates =
    what: valuesOf:
    let
      pairs = lib.concatMap (
        g:
        map (v: {
          inherit v;
          inherit (g) name;
        }) (valuesOf g)
      ) guests;
      firstUser = lib.foldl' (acc: p: acc // { ${p.v} = acc.${p.v} or p.name; }) { } pairs;
    in
    lib.concatMap (
      p:
      lib.optional (
        firstUser.${p.v} != p.name
      ) "guest ${p.name}: ${what} ${p.v} is also used by ${firstUser.${p.v}}"
    ) pairs;

  staticAddress =
    nic: lib.optional (nic.ip != null && nic.ip != "dhcp") (lib.head (lib.splitString "/" nic.ip));

  storages = lib.mapAttrsToList (id: st: st // { inherit id; }) cfg.storage;

  # The fields a storage quarry creates must set, by type.
  requiredFields = {
    dir = [ "path" ];
    nfs = [
      "server"
      "export"
    ];
    zfspool = [ "pool" ];
  };

  # What a guest needs from storage: each storage ID it names and the content that ID must allow.
  storageNeeds =
    g:
    let
      disk = if g.kind == "lxc" then "rootdir" else "images";
    in
    [
      {
        id = g.rootfs.storage;
        content = disk;
      }
    ]
    # An adopted guest has no seed image.
    ++ lib.optional (g.origin != "adopted") {
      id = g.imageStorage;
      content = if g.kind == "lxc" then "vztmpl" else "import";
    }
    ++ lib.mapAttrsToList (_: m: {
      id = m.storage;
      content = disk;
    }) g.mounts;

  storageErrors =
    g: need:
    let
      st = cfg.storage.${need.id} or null;
    in
    if st == null then
      [ "guest ${g.name}: storage ${need.id} is not in quarry.storage" ]
    else
      lib.optional (
        st.nodes != [ ] && !lib.elem g.node st.nodes
      ) "guest ${g.name}: storage ${need.id} is not on node ${g.node}"
      ++ lib.optional (
        !lib.elem need.content st.content
      ) "guest ${g.name}: storage ${need.id} does not allow ${need.content}";

  # Proxmox replicates only ZFS volumes, so every disk of the guest must be on a ZFS pool that the
  # target node also has.
  replicationErrors =
    g:
    let
      disks = lib.unique ([ g.rootfs.storage ] ++ lib.mapAttrsToList (_: m: m.storage) g.mounts);
      declared = lib.filter (id: cfg.storage ? ${id}) disks;
      target =
        t:
        if !cfg.nodes ? ${t} then
          [ "guest ${g.name}: replicate target ${t} is not in quarry.nodes" ]
        else if t == g.node then
          [ "guest ${g.name}: replicate target ${t} is its own node" ]
        else
          map (id: "guest ${g.name}: storage ${id} is not on replicate target ${t}") (
            lib.filter (id: cfg.storage.${id}.nodes != [ ] && !lib.elem t cfg.storage.${id}.nodes) declared
          );
    in
    lib.optionals (g.replicateTo != [ ]) (
      map (id: "guest ${g.name}: replication needs zfspool storage, ${id} is ${cfg.storage.${id}.type}") (
        lib.filter (id: cfg.storage.${id}.type != "zfspool") declared
      )
      ++ lib.concatMap target g.replicateTo
    );

  haErrors =
    g:
    lib.optionals (g.ha != null) (
      map (n: "guest ${g.name}: ha node ${n} is not in quarry.nodes") (
        lib.filter (n: !cfg.nodes ? ${n}) (lib.attrNames g.ha.nodes)
      )
    );

  # Errors in a list of firewall rules, each prefixed with who owns the list.
  ruleErrors =
    owner: rules:
    lib.unique (
      lib.concatMap (
        r:
        lib.optional (
          r.group != null && !cfg.firewall.groups ? ${r.group}
        ) "${owner}: firewall group ${r.group} is not in quarry.firewall.groups"
        ++ lib.optional (
          r.group == null && r.action == null
        ) "${owner}: a firewall rule needs an action or a group"
        ++ map (set: "${owner}: firewall ipset ${set} is not in quarry.firewall.ipsets") (
          lib.filter (set: !cfg.firewall.ipsets ? ${set}) (
            map (lib.removePrefix "+") (
              lib.filter (a: a != null && lib.hasPrefix "+" a) [
                r.source
                r.dest
              ]
            )
          )
        )
      ) rules
    );

  # Roles every Proxmox VE 9 cluster has (GET /access/roles, special = 1).
  builtinRoles = [
    "Administrator"
    "NoAccess"
    "PVEAdmin"
    "PVEAuditor"
    "PVEDatastoreAdmin"
    "PVEDatastoreUser"
    "PVEMappingAdmin"
    "PVEMappingUser"
    "PVEPoolAdmin"
    "PVEPoolUser"
    "PVESDNAdmin"
    "PVESDNUser"
    "PVESysAdmin"
    "PVETemplateUser"
    "PVEUserAdmin"
    "PVEVMAdmin"
    "PVEVMUser"
  ];

  # The handles Proxmox VE 9 offers in /nodes/<node>/apt/repositories.
  aptHandles = [
    "enterprise"
    "no-subscription"
    "test"
  ]
  ++
    lib.concatMap
      (
        c:
        map (k: "ceph-${c}-${k}") [
          "enterprise"
          "no-subscription"
          "test"
        ]
      )
      [
        "squid"
        "tentacle"
        "umbrella"
      ];

  nodeErrors =
    name: n:
    lib.optional (n.dns != null && lib.length n.dns.servers > 3) "node ${name}: at most 3 dns servers"
    ++ lib.optional (
      n.hosts != null && !lib.elem name (lib.concatLists (lib.attrValues n.hosts))
    ) "node ${name}: hosts must name the node itself, or the cluster cannot find it"
    ++ map (
      h:
      "node ${name}: apt repository ${h} is not a standard repository (${lib.concatStringsSep ", " aptHandles})"
    ) (lib.filter (h: !lib.elem h aptHandles) (lib.attrNames n.apt));

  accessErrors =
    let
      a = cfg.access;
    in
    lib.concatLists (
      lib.mapAttrsToList (
        id: u:
        lib.optional (builtins.match "[^@]+@[^@]+" id == null) "user ${id}: a user ID is name@realm"
        ++ map (g: "user ${id}: group ${g} is not in quarry.access.groups") (
          lib.filter (g: !a.groups ? ${g}) u.groups
        )
      ) a.users
    )
    ++ lib.concatMap (
      acl:
      lib.optional (
        !lib.elem acl.role builtinRoles && !a.roles ? ${acl.role}
      ) "acl on ${acl.path}: role ${acl.role} is not built in or in quarry.access.roles"
      ++ lib.optional (
        (acl.user == null) == (acl.group == null)
      ) "acl on ${acl.path}: name a user or a group, not both"
      ++ lib.optional (
        acl.group != null && !a.groups ? ${acl.group}
      ) "acl on ${acl.path}: group ${acl.group} is not in quarry.access.groups"
    ) a.acls
    ++ lib.concatMap (
      g:
      lib.optional (
        g.pool != null && !a.pools ? ${g.pool}
      ) "guest ${g.name}: pool ${g.pool} is not in quarry.access.pools"
    ) guests;

  backupErrors =
    id: b:
    let
      st = cfg.storage.${b.storage} or null;
    in
    (
      if st == null then
        [ "backup ${id}: storage ${b.storage} is not in quarry.storage" ]
      else
        lib.optional (
          !lib.elem "backup" st.content
        ) "backup ${id}: storage ${b.storage} does not allow backup"
    )
    ++ map (g: "backup ${id}: guest ${g} is not in quarry.guests") (
      lib.filter (g: !cfg.guests ? ${g}) b.guests
    )
    ++ lib.optional (b.guests == [ ] && !b.all) "backup ${id}: name guests or set all";

  # Each disk of a guest, named as in messages. Rootfs is slot 0; a mount's null slot is 1.
  disks =
    g:
    [
      (
        g.rootfs
        // {
          what = "rootfs";
          slot = 0;
        }
      )
    ]
    ++ lib.mapAttrsToList (path: m: m // { what = "mount ${path}"; }) g.mounts;

  # The highest slot Proxmox has on each bus.
  busLimit = {
    sata = 5;
    virtio = 15;
    scsi = 30;
  };

  diskErrors =
    g: d:
    let
      st = cfg.storage.${d.storage} or null;
    in
    if g.kind == "lxc" then
      lib.optional (
        d.bus != "scsi" || d.serial != null || d.format != null || d.cache != null || d.ssd || !d.iothread
      ) "guest ${g.name}: ${d.what} bus, serial, format, cache, ssd and iothread are only for VMs"
    else
      lib.optional (d.slot != null && d.slot > busLimit.${d.bus})
        "guest ${g.name}: ${d.what} slot ${toString d.slot} is over the ${d.bus} limit (0-${toString busLimit.${d.bus}})"
      ++
        lib.optional
          (
            d.format != null
            && st != null
            && !lib.elem st.type [
              "dir"
              "nfs"
            ]
          )
          "guest ${g.name}: ${d.what} format needs file based storage (dir or nfs), ${d.storage} is ${st.type}"
      ++ lib.optional (
        d.ssd && d.bus == "virtio"
      ) "guest ${g.name}: ${d.what} ssd is not possible on bus virtio";

  zones = lib.mapAttrsToList (id: z: z // { inherit id; }) cfg.sdn.zones;
  vnets = lib.mapAttrsToList (id: v: v // { inherit id; }) cfg.sdn.vnets;

  # Proxmox refuses longer SDN IDs, and only after the plan.
  idLength =
    kind: id:
    lib.optional (lib.stringLength id > 8) "sdn ${kind} ${id}: an ID has at most 8 characters";

  zoneErrors =
    z:
    idLength "zone" z.id
    ++ map (n: "sdn zone ${z.id}: node ${n} is not in quarry.nodes") (
      lib.filter (n: !cfg.nodes ? ${n}) z.nodes
    )
    ++ lib.optional (z.type == "vlan" && z.bridge == null) "sdn zone ${z.id}: type vlan needs bridge"
    ++ lib.optional (z.type == "vxlan" && z.peers == [ ]) "sdn zone ${z.id}: type vxlan needs peers";

  vnetErrors =
    v:
    let
      z = cfg.sdn.zones.${v.zone} or null;
    in
    idLength "vnet" v.id
    ++ (
      if z == null then
        [ "sdn vnet ${v.id}: zone ${v.zone} is not in quarry.sdn.zones" ]
      else
        lib.optional (
          z.type != "simple" && v.tag == null
        ) "sdn vnet ${v.id}: zone ${v.zone} (${z.type}) needs a tag"
    );

  # A NIC whose bridge is a vnet needs the vnet's zone on the guest's node.
  nicVnetErrors =
    g:
    lib.concatMap (
      n:
      let
        z = cfg.sdn.zones.${cfg.sdn.vnets.${n.bridge}.zone} or null;
      in
      lib.optional (
        cfg.sdn.vnets ? ${n.bridge} && z != null && z.nodes != [ ] && !lib.elem g.node z.nodes
      ) "guest ${g.name}: vnet ${n.bridge} is not on node ${g.node}"
    ) g.nics;
in
lib.concatMap (
  g:
  lib.optional (!cfg.nodes ? ${g.node}) "guest ${g.name}: node ${g.node} is not in quarry.nodes"
  ++
    lib.optional (g.image == null && g.origin != "adopted")
      "guest ${g.name}: image is needed to create the guest; set image, or origin = \"adopted\" for a guest that exists"
) guests
++ lib.concatMap (
  g:
  lib.optional
    (
      g.kind == "vm"
      && lib.length (lib.attrNames g.mounts) > 1
      && lib.any (m: m.slot == null) (lib.attrValues g.mounts)
    )
    "guest ${g.name}: give each mount a slot when a VM has more than one (mounts.\"/a\".slot = 1;), so a new mount never renumbers the others"
  ++
    lib.optional
      (
        g.kind == "lxc"
        && (
          g.cpuType != null
          || !g.guestAgent
          || !g.rng
          || g.cloudInitUser != "root"
          || !g.cloudInit
          || g.balloonMiB != 0
          || g.vga != null
        )
      )
      "guest ${g.name}: cpuType, guestAgent, rng, cloudInitUser, cloudInit, balloonMiB and vga are only for VMs"
  ++ lib.optional (
    g.kind == "lxc" && lib.any (n: n.queues != null) g.nics
  ) "guest ${g.name}: nic queues are only for VMs"
  # A container and cloud-init set the addresses; a VM without cloud-init sets its own.
  ++ lib.optionals (g.kind == "lxc" || g.cloudInit) (
    lib.concatLists (
      lib.imap0 (
        i: n:
        lib.optional (n.ip == null)
          "guest ${g.name}: nic ${toString i} needs ip (\"dhcp\" or an address)${
            lib.optionalString (g.kind == "vm") " for cloud-init"
          }"
      ) g.nics
    )
  )
  ++ lib.optional (
    g.kind == "vm"
    && !g.cloudInit
    && (g.sshKeys != [ ] || lib.any (n: n.ip != null || n.gateway != null) g.nics)
  ) "guest ${g.name}: ip, gateway and sshKeys need cloud-init; set them in the guest's config"
  ++ lib.concatLists (
    lib.mapAttrsToList
      (
        slot: paths:
        lib.optional (
          lib.length paths > 1
        ) "guest ${g.name}: mounts ${lib.concatStringsSep " and " paths} both use slot ${slot}"
      )
      (
        lib.groupBy (p: "${toString g.mounts.${p}.slot} on bus ${g.mounts.${p}.bus}") (
          lib.filter (p: g.mounts.${p}.slot != null) (lib.attrNames g.mounts)
        )
      )
  )
  ++ map (path: "guest ${g.name}: mount path ${path} must be absolute") (
    lib.filter (path: !lib.hasPrefix "/" path) (lib.attrNames g.mounts)
  )
) guests
++ lib.concatMap (g: lib.concatMap (diskErrors g) (disks g)) guests
++ lib.concatMap (g: lib.unique (lib.concatMap (storageErrors g) (storageNeeds g))) guests
++ lib.concatMap replicationErrors guests
++ lib.concatMap haErrors guests
++ lib.concatMap nicVnetErrors guests
++ lib.concatMap zoneErrors zones
++ lib.concatLists (lib.mapAttrsToList backupErrors cfg.backups)
++ accessErrors
++ lib.concatLists (lib.mapAttrsToList nodeErrors cfg.nodes)
++ lib.concatMap (
  g: lib.optionals (g.firewall != null) (ruleErrors "guest ${g.name}" g.firewall.rules)
) guests
++ lib.concatLists (
  lib.mapAttrsToList (n: rules: ruleErrors "firewall group ${n}" rules) cfg.firewall.groups
)
++ ruleErrors "firewall rules" cfg.firewall.rules
++ lib.concatLists (
  lib.mapAttrsToList (
    name: n: lib.optionals (n.firewall != null) (ruleErrors "node ${name}" n.firewall.rules)
  ) cfg.nodes
)
++ lib.concatMap vnetErrors vnets
++ lib.concatMap (
  st:
  map (n: "storage ${st.id}: node ${n} is not in quarry.nodes") (
    lib.filter (n: !cfg.nodes ? ${n}) st.nodes
  )
  ++
    lib.optional (!st.external && lib.any (f: st.${f} == null) requiredFields.${st.type})
      "storage ${st.id}: type ${st.type} needs ${lib.concatStringsSep " and " requiredFields.${st.type}}"
) storages
++ duplicates "vmid" (g: [ (toString g.vmid) ])
++ duplicates "MAC" (g: lib.concatMap (n: lib.optional (n.mac != null) n.mac) g.nics)
++ duplicates "address" (g: lib.concatMap staticAddress g.nics)
