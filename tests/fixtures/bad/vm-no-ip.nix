# expect: guest vm-01: nic 0 needs ip ("dhcp" or an address) for cloud-init
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "import"
      ];
    };
    guests.vm-01 = {
      kind = "vm";
      node = "pve-1";
      vmid = 301;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-vm/nixos.qcow2";
      nics = [ { bridge = "vmbr1"; } ];
    };
  };
}
