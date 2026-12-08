# expect: user bob: a user ID is name@realm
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
    access.users.bob = { };
  };
}
