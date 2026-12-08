# expect: of at most 20 letters, digits, _ or -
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
        "/srv/data" = {
          storage = "local";
          sizeGiB = 1;
          serial = "my data";
        };
      };
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
    };
  };
}
