# expect: guest a: storage tank is not on node pve-1
{
  quarry = {
    nodes.pve-1 = { };
    nodes.pve-2 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "vztmpl"
        "import"
        "iso"
        "backup"
      ];
    };
    storage.tank = {
      type = "zfspool";
      pool = "tank";
      content = [ "images" ];
      nodes = [ "pve-2" ];
    };
    guests.a = {
      kind = "vm";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "tank";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-image/seed";
    };
  };
}
