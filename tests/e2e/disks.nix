# The disks end-to-end data: a VM with its root and a data disk on virtio, the data disk with a serial,
# in the states tests/e2e/disks.sh walks through.
{
  image,
  guest ? true,
  retired ? [ ],
}:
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
          e2e-disks-01 = {
            kind = "vm";
            node = "quarry-pve-1";
            vmid = 211;
            memoryMiB = 1024;
            rootfs = {
              storage = "local";
              sizeGiB = 8;
              bus = "virtio";
              format = "raw";
            };
            mounts."/srv/data" = {
              storage = "local";
              sizeGiB = 1;
              bus = "virtio";
              slot = 1;
              serial = "data";
              format = "qcow2";
            };
            nics = [
              {
                bridge = "vmbr1";
                mac = "02:00:00:00:02:11";
                ip = "10.99.0.41/24";
                gateway = "10.99.0.1";
              }
            ];
            inherit image;
            tags = [ "quarry-e2e" ];
          };
        }
      else
        { };
  };
}
