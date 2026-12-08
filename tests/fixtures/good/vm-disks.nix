# A VM with virtio disks found by serial in the guest, and a sata disk on the same slot number.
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
    guests.vm-01 = {
      kind = "vm";
      node = "pve-1";
      vmid = 202;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
        bus = "virtio";
        format = "raw";
      };
      mounts = {
        "/srv/data" = {
          storage = "local";
          sizeGiB = 2;
          slot = 1;
          bus = "virtio";
          serial = "data";
          format = "qcow2";
          cache = "writeback";
        };
        "/scratch" = {
          storage = "local";
          sizeGiB = 1;
          slot = 1;
          bus = "sata";
          ssd = true;
          backup = false;
        };
      };
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
    };
  };
}
