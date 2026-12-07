# What runs inside web-01: SSH for deploy-rs and nginx with one page.
{ modulesPath, pkgs, ... }:
{
  imports = [ "${modulesPath}/virtualisation/proxmox-lxc.nix" ];

  services.openssh.enable = true;
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./keys/deploy.pub ];

  services.nginx = {
    enable = true;
    virtualHosts.default.root = pkgs.writeTextDir "index.html" "web-01: version 1\n";
  };
  networking.firewall.allowedTCPPorts = [ 80 ];

  system.stateVersion = "26.11";
}
