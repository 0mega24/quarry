# expect: guest a: storage tnak is not in quarry.storage
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "vztmpl"
        "import"
        "iso"
        "backup"
      ];
    };
    guests.a = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "tnak";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-image/seed";
    };
  };
}
