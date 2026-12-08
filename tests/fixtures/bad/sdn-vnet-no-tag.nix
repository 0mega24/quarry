# expect: sdn vnet net1: zone vx (vxlan) needs a tag
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    sdn.zones.vx = {
      type = "vxlan";
      peers = [ "10.0.0.1" ];
    };
    sdn.vnets.net1.zone = "vx";
  };
}
