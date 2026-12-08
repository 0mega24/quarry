# expect: guest a: storage tank is not on replicate target pve-2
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
        nodes = [ "pve-1" ];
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
      replicateTo = [ "pve-2" ];
    };
  };
}
