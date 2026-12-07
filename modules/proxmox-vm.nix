# The guest side of a quarry VM: a qcow2 UEFI seed image that takes its name, addresses and root's
# SSH keys from Proxmox cloud-init, with the QEMU guest agent and a serial console.
{ lib, modulesPath, ... }:
{
  imports = [
    "${modulesPath}/profiles/qemu-guest.nix"
    "${modulesPath}/virtualisation/disk-image.nix"
  ];

  image.format = "qcow2";
  boot.kernelParams = [ "console=ttyS0" ];

  services = {
    qemuGuest.enable = true;
    cloud-init = {
      enable = true;
      network.enable = true;
    };
    openssh.enable = lib.mkDefault true;
  };

  # cloud-init owns the network and the host name.
  networking = {
    useDHCP = false;
    hostName = lib.mkDefault "";
  };
}
