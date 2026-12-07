# expect: is not of type `"dhcp" or an IPv4 address with a prefix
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
          ip = "10.99.0.21";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-t/t.tar.xz";
    };
  };
}
