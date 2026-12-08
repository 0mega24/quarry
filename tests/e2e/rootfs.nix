# The rootfs end-to-end data: an xfs VM and a btrfs VM, each from its seed image.
{
  images,
  guest ? true,
  retired ? [ ],
}:
let
  # Each type has its own VMID, MAC and address, so the tests never touch each other's guest.
  n = {
    xfs = 1;
    btrfs = 2;
  };
  vm = type: {
    kind = "vm";
    node = "quarry-pve-1";
    vmid = 220 + n.${type};
    memoryMiB = 1024;
    rootfs = {
      storage = "local";
      sizeGiB = 10;
    };
    nics = [
      {
        bridge = "vmbr1";
        mac = "02:00:00:00:02:2${toString n.${type}}";
        ip = "10.99.0.5${toString n.${type}}/24";
        gateway = "10.99.0.1";
      }
    ];
    image = images.${type};
    tags = [ "quarry-e2e" ];
  };
in
{
  quarry = {
    inherit retired;
    nodes.quarry-pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "import"
      ];
    };
    guests =
      if guest then
        {
          e2e-xfs-01 = vm "xfs";
          e2e-btrfs-01 = vm "btrfs";
        }
      else
        { };
  };
}
