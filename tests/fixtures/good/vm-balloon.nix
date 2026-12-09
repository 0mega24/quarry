# A VM with a fixed balloon floor: memory.floating is set.
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "import"
      ];
    };
    guests.vm-01 = {
      kind = "vm";
      node = "pve-1";
      vmid = 301;
      memoryMiB = 2048;
      balloonMiB = 1024;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-vm/nixos.qcow2";
      nics = [
        {
          bridge = "vmbr1";
          ip = "dhcp";
        }
      ];
    };
  };
}
