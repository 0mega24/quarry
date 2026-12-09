# expect: guest vm-01: ip, gateway and sshKeys need cloud-init; set them in the guest's config
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [ "images" ];
    };
    guests.vm-01 = {
      origin = "adopted";
      kind = "vm";
      node = "pve-1";
      vmid = 301;
      cloudInit = false;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          ip = "dhcp";
        }
      ];
    };
  };
}
