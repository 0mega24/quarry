# expect: backup nightly: storage tank does not allow backup
{
  quarry = {
    nodes.pve-1 = { };
    storage = {
      local = {
        type = "dir";
        external = true;
        content = [
          "rootdir"
          "vztmpl"
          "backup"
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
    };
    backups.nightly = {
      storage = "tank";
      guests = [ "a" ];
    };
  };
}
