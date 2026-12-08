# expect: firewall group web: firewall ipset lan is not in quarry.firewall.ipsets
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    firewall.groups.web = [
      {
        action = "ACCEPT";
        source = "+lan";
      }
    ];
  };
}
