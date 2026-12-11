# One container next to raw objects: a resource, a data source and an import, as plain JSON.
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    guests.web-01 = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      cores = 2;
      memoryMiB = 1024;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          mac = "02:00:00:00:02:01";
          ip = "10.99.0.21/24";
          gateway = "10.99.0.1";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-tarball/tarball/nixos-system-x86_64-linux.tar.xz";
      sshKeys = [ "ssh-ed25519 AAAAexample test" ];
      tags = [ "web" ];
      mounts."/srv/data" = {
        storage = "local";
        sizeGiB = 2;
      };
    };
  };

  quarry.resources.proxmox_virtual_environment_user_token.ci = {
    user_id = "ci@pve";
    token_name = "deploy";
    comment = "A resource that the typed options do not make";
  };
  quarry.data.proxmox_virtual_environment_version.pve = { };
  quarry.imports = [
    {
      to = "proxmox_virtual_environment_user_token.ci";
      id = "ci@pve!deploy";
    }
  ];
}
