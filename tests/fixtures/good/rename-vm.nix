# A VM that quarry made, renamed from vm-old to vm-new: moved blocks for the guest, its seed file,
# its pool membership and its firewall, and no resource left under the old name.
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "import"
      ];
    };
    access.pools.web = { };
    guests.vm-new = {
      kind = "vm";
      node = "pve-1";
      vmid = 202;
      renamedFrom = "vm-old";
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          mac = "02:00:00:00:02:02";
          ip = "10.99.0.22/24";
          gateway = "10.99.0.1";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
      pool = "web";
      firewall.rules = [
        {
          action = "ACCEPT";
          proto = "tcp";
          dport = "22";
        }
      ];
    };
  };
}
