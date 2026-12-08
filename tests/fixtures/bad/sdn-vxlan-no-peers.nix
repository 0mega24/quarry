# expect: sdn zone vx: type vxlan needs peers
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    sdn.zones.vx.type = "vxlan";
  };
}
