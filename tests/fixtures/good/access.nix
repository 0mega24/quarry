# Access as data: a role, a group with a user in it, ACLs for the group and for a built-in role, and
# a pool with a container in it.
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
    access = {
      roles.VMWatcher = [
        "VM.Audit"
        "VM.Console"
      ];
      groups.ops.comment = "operators";
      users."alice@pve" = {
        groups = [ "ops" ];
        email = "alice@example.org";
      };
      acls = [
        {
          path = "/pool/web";
          role = "VMWatcher";
          group = "ops";
        }
        {
          path = "/";
          role = "PVEAuditor";
          user = "alice@pve";
          propagate = false;
        }
      ];
      pools.web.comment = "web guests";
    };
    guests.a = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      image = "/nix/store/00000000000000000000000000000000-image/seed";
      pool = "web";
    };
  };
}
