# An adopted container, renamed from ct-old to ct-new, with everything around it: pool, firewall,
# replication and HA. Moved blocks for each, and no import blocks: the guest is in the state already.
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
    guests.ct-new = {
      kind = "lxc";
      node = "pve-1";
      vmid = 241;
      origin = "adopted";
      renamedFrom = "ct-old";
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
