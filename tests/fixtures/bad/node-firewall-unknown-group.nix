# expect: node pve-1: firewall group web is not in quarry.firewall.groups
{
  quarry.nodes.pve-1.firewall.rules = [ { group = "web"; } ];
}
