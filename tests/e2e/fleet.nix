# The end-to-end data: the testbed nodes and one container, in the states the test walks through.
{
  image,
  guest ? true,
  retired ? [ ],
}:
{
  quarry = {
    inherit retired;
    nodes = {
      quarry-pve-1 = { };
      quarry-pve-2 = { };
      quarry-pve-3 = { };
    };
    guests =
      if !guest then
        { }
      else
        {
          e2e-lxc-01 = {
            kind = "lxc";
            node = "quarry-pve-1";
            vmid = 201;
            memoryMiB = 512;
            rootfs = {
              storage = "local";
              sizeGiB = 4;
            };
            nics = [
              {
                bridge = "vmbr1";
                mac = "02:00:00:00:02:01";
                ip = "10.99.0.21/24";
                gateway = "10.99.0.1";
              }
            ];
            inherit image;
            tags = [ "quarry-e2e" ];
          };
        };
  };
}
