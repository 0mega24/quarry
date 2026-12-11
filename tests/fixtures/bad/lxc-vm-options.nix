# expect: guest web-01: cpuType, guestAgent, rng, cloudInitUser, cloudInit, balloonMiB and vga are only for VMs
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
      cpuType = "host";
    };
  };
}
