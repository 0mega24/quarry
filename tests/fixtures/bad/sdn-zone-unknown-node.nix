# expect: sdn zone vx: node pve-9 is not in quarry.nodes
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    sdn.zones.vx = {
      type = "vxlan";
      peers = [ "10.0.0.1" ];
      nodes = [ "pve-9" ];
    };
  };
}
