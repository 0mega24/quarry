# adopt = true (deprecated) plans as origin = "adopted": the output of good/adopt-vm.nix, and a warning.
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [ "images" ];
    };
    guests.vm-01 = {
      kind = "vm";
      node = "pve-1";
      vmid = 242;
      adopt = true;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          mac = "02:00:00:00:02:42";
          ip = "10.99.0.72/24";
          gateway = "10.99.0.1";
        }
      ];
    };
  };
}
