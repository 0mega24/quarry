# An existing VM made without cloud-init (as nixmox made them): no cloud-init drive and no IP in
# the data, Proxmox's own balloon, an iothread-less root disk and a serial console as display.
{
  quarry = {
    nodes.pve-1 = { };
    storage.local-zfs = {
      type = "zfspool";
      pool = "rpool/data";
      external = true;
      content = [ "images" ];
    };
    guests.edge-01 = {
      origin = "adopted";
      kind = "vm";
      node = "pve-1";
      vmid = 150;
      cores = 2;
      memoryMiB = 2048;
      balloonMiB = null;
      cpuType = "host";
      cloudInit = false;
      vga = "serial0";
      rootfs = {
        storage = "local-zfs";
        sizeGiB = 24;
        serial = "nixmox-os";
        ssd = true;
        iothread = false;
      };
      nics = [
        {
          bridge = "vmbr0";
          mac = "02:77:00:00:50:01";
        }
        {
          bridge = "nxnet";
          mac = "02:77:00:00:50:02";
          mtu = 1450;
        }
      ];
    };
  };
}
