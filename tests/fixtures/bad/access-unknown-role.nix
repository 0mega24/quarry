# expect: acl on /vms: role Nope is not built in or in quarry.access.roles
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
    access.acls = [
      {
        path = "/vms";
        role = "Nope";
        user = "root@pam";
      }
    ];
  };
}
