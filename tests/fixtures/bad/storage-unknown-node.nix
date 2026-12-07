# expect: storage tank: node pve-9 is not in quarry.nodes
{
  quarry = {
    nodes.pve-1 = { };
    storage.tank = {
      type = "zfspool";
      pool = "tank";
      content = [ "images" ];
      nodes = [ "pve-9" ];
    };
  };
}
