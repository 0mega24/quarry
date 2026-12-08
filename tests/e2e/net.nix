# The network end-to-end data: a bridge and a VLAN on quarry-pve-3, and a VXLAN vnet with one
# container on quarry-pve-1 and one on quarry-pve-3, in the states tests/e2e/net.sh walks through.
{
  image,
  node ? true,
  nodeMtu ? null,
  sdn ? false,
  retired ? [ ],
}:
let
  guest = vmid: node: n: {
    kind = "lxc";
    inherit node vmid image;
    memoryMiB = 512;
    rootfs = {
      storage = "local";
      sizeGiB = 8;
    };
    nics = [
      {
        bridge = "e2enet";
        mac = "02:00:00:00:02:0${toString n}";
        ip = "10.251.0.1${toString n}/24";
      }
    ];
    tags = [ "quarry-e2e" ];
  };
in
{
  quarry = {
    inherit retired;
    nodes = {
      quarry-pve-1 = { };
      quarry-pve-2 = { };
      quarry-pve-3.network =
        if node then
          {
            bridges.vmbr9 = {
              mtu = nodeMtu;
            };
            vlans."vmbr9.42" = {
              interface = "vmbr9";
              tag = 42;
              address = "10.42.0.13/24";
            };
          }
        else
          { };
    };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    sdn =
      if sdn then
        {
          # The testbed's underlay (nxnet) has MTU 1450; VXLAN takes 50.
          zones.e2evx = {
            type = "vxlan";
            peers = [
              "10.77.0.31"
              "10.77.0.32"
              "10.77.0.33"
            ];
            mtu = 1400;
          };
          vnets.e2enet = {
            zone = "e2evx";
            tag = 10043;
            subnets."10.251.0.0/24" = { };
          };
        }
      else
        { };
    guests =
      if sdn then
        {
          e2e-net-01 = guest 204 "quarry-pve-1" 4;
          e2e-net-02 = guest 205 "quarry-pve-3" 5;
        }
      else
        { };
  };
}
