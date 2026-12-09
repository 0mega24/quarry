# An existing container that quarry adopts with everything around it: pool, firewall options and
# rules, HA resource and rule, and a replication job. Import blocks, and no seed file.
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    storage.tank = {
      type = "zfspool";
      pool = "tank";
      external = true;
      content = [ "rootdir" ];
    };
    access.pools.web = { };
    guests.a = {
      kind = "lxc";
      node = "pve-1";
      vmid = 241;
      origin = "adopted";
      rootfs = {
        storage = "tank";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          ip = "dhcp";
        }
      ];
      pool = "web";
      firewall.rules = [
        {
          action = "ACCEPT";
          proto = "tcp";
          dport = "22";
        }
      ];
      replicateTo = [ "pve-2" ];
      ha.nodes.pve-1 = 1;
    };
  };
}
