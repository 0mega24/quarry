# A container on ZFS, replicated to a second node and kept running there by HA if its node fails.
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
      replicateTo = [ "pve-2" ];
      ha.nodes = {
        pve-1 = 2;
        pve-2 = 1;
      };
    };
  };
}
