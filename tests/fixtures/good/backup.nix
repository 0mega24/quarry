# Backup jobs as data: one guest every night with a retention policy, and every guest once a week.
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
    backups = {
      nightly = {
        storage = "local";
        schedule = "02:30";
        guests = [ "a" ];
        keep = {
          last = 3;
          daily = 7;
          weekly = 4;
        };
      };
      weekly = {
        storage = "local";
        schedule = "sun 04:00";
        all = true;
        mode = "stop";
      };
    };
  };
}
