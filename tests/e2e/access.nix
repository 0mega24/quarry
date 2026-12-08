# The access end-to-end data: a role, a group, a user in it, two ACLs and a pool with a container,
# in the states tests/e2e/access.sh walks through.
{
  image,
  guest ? true,
  privileges ? [ "VM.Audit" ],
  retired ? [ ],
}:
{
  quarry = {
    inherit retired;
    nodes.quarry-pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    access =
      if guest then
        {
          roles.e2erole = privileges;
          groups.e2eops.comment = "quarry e2e";
          users."e2euser@pve" = {
            groups = [ "e2eops" ];
            comment = "quarry e2e";
          };
          acls = [
            {
              path = "/pool/e2epool";
              role = "e2erole";
              group = "e2eops";
            }
            {
              path = "/";
              role = "PVEAuditor";
              user = "e2euser@pve";
              propagate = false;
            }
          ];
          pools.e2epool.comment = "quarry e2e";
        }
      else
        { };
    guests =
      if guest then
        {
          e2e-acc-01 = {
            kind = "lxc";
            node = "quarry-pve-1";
            vmid = 207;
            inherit image;
            memoryMiB = 512;
            rootfs = {
              storage = "local";
              sizeGiB = 8;
            };
            nics = [
              {
                bridge = "vmbr1";
                mac = "02:00:00:00:02:07";
                ip = "10.99.0.27/24";
                gateway = "10.99.0.1";
              }
            ];
            tags = [ "quarry-e2e" ];
            pool = "e2epool";
          };
        }
      else
        { };
  };
}
