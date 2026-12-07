# What runs inside vm-01: SSH for deploy-rs, nginx with one page, and the data disk quarry added.
{ pkgs, ... }:
{
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./keys/deploy.pub ];

  # quarry's data disk for /srv/data is the VM's scsi1. Formatted on the first boot.
  fileSystems."/srv/data" = {
    device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1";
    fsType = "ext4";
    autoFormat = true;
  };

  services.nginx = {
    enable = true;
    virtualHosts.default.root = pkgs.writeTextDir "index.html" "vm-01: version 1\n";
  };
  networking.firewall.allowedTCPPorts = [ 80 ];

  system.stateVersion = "26.11";
}
