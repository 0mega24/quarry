# expect: guest a: ha node pve-9 is not in quarry.nodes
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    storage = {
      local = {
        type = "dir";
        external = true;
        content = [ "vztmpl" ];
      };
      tank = {
        type = "zfspool";
        pool = "tank";
        content = [ "rootdir" ];
      };
    };
    guests.a = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "tank";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-image/seed";
      ha.nodes.pve-9 = 1;
    };
  };
}
