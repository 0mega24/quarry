# expect: guest a: vnet net1 is not on node pve-2
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    sdn.zones.s = {
      type = "simple";
      nodes = [ "pve-1" ];
    };
    sdn.vnets.net1.zone = "s";
    guests.a = {
      kind = "lxc";
      node = "pve-2";
      vmid = 201;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "net1";
          ip = "dhcp";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-image/seed";
    };
  };
}
