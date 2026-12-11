# expect: guest web-01: nic queues are only for VMs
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
    guests.web-01 = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-tarball/seed.tar.xz";
      nics = [
        {
          bridge = "vmbr1";
          ip = "dhcp";
          queues = 2;
        }
      ];
    };
  };
}
