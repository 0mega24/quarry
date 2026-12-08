# expect: guest a: replication needs zfspool storage, local is dir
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
        content = [
          "vztmpl"
          "rootdir"
        ];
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
        storage = "local";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-image/seed";
      replicateTo = [ "pve-2" ];
    };
  };
}
