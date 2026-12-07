# The smallest useful NixOS container: SSH for root with the key Proxmox writes at creation.
{ modulesPath, ... }:
{
  imports = [ "${modulesPath}/virtualisation/proxmox-lxc.nix" ];
  services.openssh.enable = true;
  system.stateVersion = "26.11";
}
