# The Proxmox side: which node, how big, which storage, which network. Plain data, checked by quarry.
{
  quarry = {
    nodes.quarry-pve-1 = { };
    # The node's built-in directory storage: Proxmox made it, so quarry only names it.
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "rootdir"
        "vztmpl"
        "import"
      ];
    };

    # A NixOS container.
    guests.web-01 = {
      kind = "lxc";
      node = "quarry-pve-1";
      vmid = 301;
      cores = 1;
      memoryMiB = 1024;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      # A data volume on its own storage, kept in backups.
      mounts."/srv/data" = {
        storage = "local";
        sizeGiB = 2;
      };
      nics = [
        {
          bridge = "vmbr1";
          mac = "02:00:00:00:03:01";
          ip = "10.99.0.30/24";
          gateway = "10.99.0.1";
        }
      ];
      sshKeys = [ (builtins.readFile ./keys/deploy.pub) ];
      tags = [ "walkthrough" ];
    };

    # A full NixOS VM: UEFI, its own kernel, cloud-init for the address and keys.
    guests.vm-01 = {
      kind = "vm";
      node = "quarry-pve-1";
      vmid = 302;
      cores = 2;
      memoryMiB = 2048;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      # A second disk (scsi1); vm-01.nix formats and mounts it.
      mounts."/srv/data" = {
        storage = "local";
        sizeGiB = 2;
      };
      nics = [
        {
          bridge = "vmbr1";
          mac = "02:00:00:00:03:02";
          ip = "10.99.0.31/24";
          gateway = "10.99.0.1";
        }
      ];
      sshKeys = [ (builtins.readFile ./keys/deploy.pub) ];
      tags = [ "walkthrough" ];
    };
  };
}
