# expect: guest vm-01: rootfs format needs file based storage (dir or nfs), tank is zfspool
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
    storage.tank = {
      type = "zfspool";
      pool = "rpool/data";
      content = [ "images" ];
    };
    guests.vm-01 = {
      kind = "vm";
      node = "pve-1";
      vmid = 202;
      rootfs = {
        sizeGiB = 8;
        storage = "tank";
        format = "raw";
      };
      mounts = {
      };
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
    };
  };
}
