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

  haRule = name: g: {
    rule = "quarry-${name}";
    type = "node-affinity";
    resources = [ "\${proxmox_haresource.${name}.resource_id}" ];
    inherit (g.ha) nodes strict;
  };

  # Blocks replacement while the guest is in the data; quarry plan guards removal.
  preventDestroy = name: !(lib.elem name cfg.retired);

  container = name: g: {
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
    operating_system = {
      template_file_id = templateId name;
      type = "nixos";
    };
    network_interface = map (
      n:
      {
        inherit (n) name bridge;
      }
      // lib.optionalAttrs (n.mac != null) { mac_address = n.mac; }
      // lib.optionalAttrs (n.mtu != null) { inherit (n) mtu; }
    ) g.nics;
    initialization = {
      hostname = name;
      ip_config = ipConfig g;
    }
    // lib.optionalAttrs (g.sshKeys != [ ]) { user_account.keys = sshKeys g; };
    lifecycle = {
      prevent_destroy = preventDestroy name;
      ignore_changes = [ "operating_system" ] ++ placement g;
    };
  };

  # A QEMU VM booted from the seed image with UEFI. Proxmox cloud-init sets the name, the
  # addresses and root's keys; the image's NixOS reads them (quarry.nixosModules.proxmox-vm).
  vm = name: g: {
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
    cpu.cores = g.cores;
    memory.dedicated = g.memoryMiB;
    agent.enabled = true;
    operating_system.type = "l26";
    scsi_hardware = "virtio-scsi-single";
    serial_device = [ { device = "socket"; } ];
    disk = [
      {
        interface = "scsi0";
        datastore_id = storageRef g.rootfs.storage;
        import_from = templateId name;
        size = g.rootfs.sizeGiB;
        discard = "on";
        iothread = true;
      }
    ]
    ++ lib.imap1 (i: path: {
      interface = "scsi${toString i}";
      datastore_id = storageRef g.mounts.${path}.storage;
      size = g.mounts.${path}.sizeGiB;
      inherit (g.mounts.${path}) backup;
      discard = "on";
      iothread = true;
    }) (lib.attrNames g.mounts);
    # The provider types this as a list of objects, so every key is present; null means unset.
    network_device = map (n: {
      inherit (n) bridge mtu;
      mac_address = n.mac;
      model = "virtio";
      enabled = null;
      disconnected = false;
      firewall = false;
      queues = null;
      rate_limit = null;
      trunks = null;
      vlan_id = null;
    }) g.nics;
    initialization = {
      datastore_id = storageRef g.rootfs.storage;
      ip_config = ipConfig g;
    }
    // lib.optionalAttrs (g.sshKeys != [ ]) {
      user_account = {
        username = "root";
        keys = sshKeys g;
      };
    };
    lifecycle = {
      prevent_destroy = preventDestroy name;
      ignore_changes = [ "disk[0].import_from" ] ++ placement g;
    };
  };

  withHa = lib.filterAttrs (_: g: g.ha != null) cfg.guests;
  ofKind = kind: lib.filterAttrs (_: g: g.kind == kind) cfg.guests;

  created = lib.filterAttrs (_: st: !st.external) cfg.storage;
  ofType = type: lib.mapAttrs storageResource (lib.filterAttrs (_: st: st.type == type) created);

  resources = lib.filterAttrs (_: v: v != { }) {
    proxmox_storage_directory = ofType "dir";
    proxmox_storage_nfs = ofType "nfs";
    proxmox_storage_zfspool = ofType "zfspool";
    proxmox_virtual_environment_file = lib.mapAttrs' (
      name: g: lib.nameValuePair (templateName name) (templateResource name g)
    ) cfg.guests;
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
  # Not used by OpenTofu: quarry plan reads it to allow these guests to be destroyed.
  locals.quarry_retired = cfg.retired;
}
# OpenTofu rejects an empty resource block, so it is left out when there is nothing to manage.
// lib.optionalAttrs (resources != { }) { resource = resources; }
