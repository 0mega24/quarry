# A container and a VM with a boot order; Proxmox starts lower orders first.
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
        "images"
        "import"
      ];
    };
    guests.web-01 = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          ip = "10.99.0.21/24";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-tarball/tarball/nixos-system-x86_64-linux.tar.xz";
      startup = {
        order = 30;
        up = 10;
        down = 15;
      };
    };
    guests.vm-01 = {
      kind = "vm";
      node = "pve-1";
      vmid = 202;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          ip = "10.99.0.22/24";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
      startup.order = 0;
    };
  };
}
