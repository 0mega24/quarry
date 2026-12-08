# expect: user bob@pve: group ops is not in quarry.access.groups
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
    access.users."bob@pve".groups = [ "ops" ];
  };
}
