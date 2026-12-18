# expect: guest a: renamedFrom a is its own name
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
      renamedFrom = "a";
      rootfs = {
        storage = "local";
        sizeGiB = 4;
      };
      image = "/nix/store/00000000000000000000000000000000-t/t.tar.xz";
    };
  };
}
