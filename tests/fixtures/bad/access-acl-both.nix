# expect: acl on /: name a user or a group, not both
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
    access.groups.ops = { };
    access.acls = [
      {
        path = "/";
        role = "PVEAuditor";
        user = "root@pam";
        group = "ops";
      }
    ];
  };
}
