# An existing VM that quarry adopts: an import block for the VM, no seed file and no import_from.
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
      origin = "adopted";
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
