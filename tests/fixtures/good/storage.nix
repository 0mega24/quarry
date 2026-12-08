# Storage as data: the built-in local (external, only checked), a ZFS pool on every node, an NFS
# share on one node, and a dir. A VM on the ZFS pool with a data disk on the share.
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    storage = {
      local = {
        type = "dir";
        external = true;
        content = [
          "vztmpl"
          "import"
        ];
      };
      tank = {
        type = "zfspool";
        pool = "tank";
        content = [
          "images"
          "rootdir"
        ];
      };
      share = {
        type = "nfs";
        server = "10.0.0.5";
        export = "/srv/proxmox";
        content = [ "images" ];
        nodes = [ "pve-1" ];
      };
      scratch = {
        type = "dir";
        path = "/srv/scratch";
        content = [ "backup" ];
      };
    };
    guests.vm-01 = {
      kind = "vm";
      node = "pve-1";
      vmid = 202;
      rootfs = {
        storage = "tank";
        sizeGiB = 8;
      };
      mounts."/srv/data" = {
        storage = "share";
        sizeGiB = 2;
      };
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
    };
  };
}
