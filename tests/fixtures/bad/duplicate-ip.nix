# expect: guest b: address 10.99.0.21 is also used by a
{
  quarry = {
    nodes.pve-1 = { };
    guests.a = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "local";
        sizeGiB = 4;
      };
      nics = [
        {
          bridge = "vmbr1";
          mac = "02:00:00:00:02:01";
          ip = "10.99.0.21/24";
          gateway = "10.99.0.1";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-t/t.tar.xz";
    };
    guests.b = {
      kind = "lxc";
      node = "pve-1";
      vmid = 202;
      rootfs = {
        storage = "local";
        sizeGiB = 4;
      };
      nics = [
        {
          bridge = "vmbr1";
          ip = "10.99.0.21/24";
          gateway = "10.99.0.1";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-t/t.tar.xz";
    };
  };
}
