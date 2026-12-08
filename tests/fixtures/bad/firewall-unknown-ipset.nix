# expect: guest a: firewall ipset admins is not in quarry.firewall.ipsets
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    guests.a = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          ip = "dhcp";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-image/seed";
      firewall.rules = [
        {
          action = "ACCEPT";
          source = "+admins";
        }
      ];
    };
  };
}
