# The Proxmox box: which node, how big, which storage, which network. Plain data, checked by quarry.
{
  quarry = {
    nodes.quarry-pve-1 = { };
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
  };
}
