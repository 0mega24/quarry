# expect: sdn zone v: type vlan needs bridge
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    sdn.zones.v.type = "vlan";
  };
}
