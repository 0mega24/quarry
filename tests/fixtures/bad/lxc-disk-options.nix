# expect: guest vm-01: rootfs bus, serial, format, cache, ssd and iothread are only for VMs
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "import"
        "rootdir"
        "vztmpl"
      ];
    };
    guests.vm-01 = {
      kind = "lxc";
      node = "pve-1";
      vmid = 202;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
        cache = "writeback";
      };
      mounts = {
      };
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
    };
  };
}
