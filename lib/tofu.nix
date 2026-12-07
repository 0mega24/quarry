# Turns checked quarry data into OpenTofu JSON for the bpg/proxmox provider (v0.123).
# Provider settings (endpoint, token) come from PROXMOX_VE_* environment variables.
{ lib }:
cfg:
let
  # One upload per (node, storage, image): guests that share an image share the file.
  imageHash = g: builtins.substring 0 8 (builtins.hashString "sha256" g.image);
  templateName = g: "tmpl-${g.node}-${g.imageStorage}-${imageHash g}";

  templateResource = g: {
    node_name = g.node;
    datastore_id = g.imageStorage;
    content_type = "vztmpl";
    source_file = {
      path = g.image;
      # Every NixOS tarball has the same base name; the hash keeps different images apart.
      file_name = "${imageHash g}-${builtins.baseNameOf g.image}";
    };
  };

  container = name: g: {
    node_name = g.node;
    vm_id = g.vmid;
    inherit (g) tags unprivileged started;
    start_on_boot = g.startOnBoot;
    # NixOS uses systemd in the container, which needs nesting.
    features.nesting = true;
    cpu.cores = g.cores;
    memory = {
      dedicated = g.memoryMiB;
      swap = g.swapMiB;
    };
    disk = {
      datastore_id = g.rootfs.storage;
      size = g.rootfs.sizeGiB;
    };
    operating_system = {
      template_file_id = "\${proxmox_virtual_environment_file.${templateName g}.id}";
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
      ip_config = map (n: {
        ipv4 = {
          address = n.ip;
        }
        // lib.optionalAttrs (n.gateway != null) { inherit (n) gateway; };
      }) g.nics;
    }
    // lib.optionalAttrs (g.sshKeys != [ ]) { user_account.keys = g.sshKeys; };
    # Blocks replacement while the guest is in the data; quarry plan guards removal.
    lifecycle.prevent_destroy = !(lib.elem name cfg.retired);
  };

  lxc = lib.filterAttrs (_: g: g.kind == "lxc") cfg.guests;

  resources = lib.filterAttrs (_: v: v != { }) {
    proxmox_virtual_environment_file = lib.listToAttrs (
      lib.mapAttrsToList (_: g: lib.nameValuePair (templateName g) (templateResource g)) lxc
    );
    proxmox_virtual_environment_container = lib.mapAttrs container lxc;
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
