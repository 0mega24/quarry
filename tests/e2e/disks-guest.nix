# The disks end-to-end VM: the quarry VM image, and its data disk found by the serial quarry gives it.
{
  imports = [ ../../modules/proxmox-vm.nix ];
  fileSystems."/srv/data" = {
    device = "/dev/disk/by-id/virtio-data";
    fsType = "xfs";
    autoFormat = true;
  };
  system.stateVersion = "26.11";
}
