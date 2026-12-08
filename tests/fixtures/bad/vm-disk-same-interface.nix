# expect: guest vm-01: mounts /a and /b both use slot 1 on bus virtio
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
      kind = "vm";
      node = "pve-1";
      vmid = 202;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      mounts = {
        "/a" = {
          storage = "local";
          sizeGiB = 1;
          bus = "virtio";
          slot = 1;
        };
        "/b" = {
          storage = "local";
          sizeGiB = 1;
          bus = "virtio";
          slot = 1;
        };
      };
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
    };
  };
}
