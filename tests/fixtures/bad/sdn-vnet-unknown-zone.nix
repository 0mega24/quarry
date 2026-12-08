# expect: sdn vnet net1: zone nope is not in quarry.sdn.zones
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    sdn.vnets.net1.zone = "nope";
  };
}
