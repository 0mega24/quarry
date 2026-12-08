# expect: sdn vnet toolongid: an ID has at most 8 characters
{
  quarry = {
    nodes = {
      pve-1 = { };
      pve-2 = { };
    };
    sdn.zones.s.type = "simple";
    sdn.vnets.toolongid.zone = "s";
  };
}
