# expect: guest b: renamedFrom a is the name of another guest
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
        sizeGiB = 4;
      };
      image = "/nix/store/00000000000000000000000000000000-t/t.tar.xz";
    };
    guests.b = {
      kind = "lxc";
      node = "pve-1";
      vmid = 202;
      renamedFrom = "a";
      rootfs = {
        storage = "local";
        sizeGiB = 4;
      };
      image = "/nix/store/00000000000000000000000000000000-t/t.tar.xz";
    };
  };
}
