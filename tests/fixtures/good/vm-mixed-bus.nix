# Two data disks with slot 1 on two buses: the disks are in bus and slot order, not path order, so
# renaming a mount never reorders them.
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
      vmid = 202;
      cores = 2;
      memoryMiB = 2048;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      mounts = {
        "/srv/data" = {
          storage = "local";
          sizeGiB = 2;
          slot = 1;
        };
        "/data" = {
          storage = "local";
          sizeGiB = 4;
          slot = 1;
          bus = "virtio";
        };
      };
      nics = [
        {
          bridge = "vmbr1";
          mac = "02:00:00:00:02:02";
          ip = "10.99.0.22/24";
          gateway = "10.99.0.1";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
      # readFile of a .pub file ends in a newline; Proxmox stores the key without it.
      sshKeys = [ "ssh-ed25519 AAAAexample test\n" ];
      tags = [ "web" ];
    };
  };
}
