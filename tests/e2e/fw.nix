# The firewall end-to-end data: the cluster firewall on (input policy ACCEPT, so the nodes stay
# reachable), an IP set, an alias, a security group, and a container that drops what its rules do
# not allow, and a node rule that drops ping to quarry-pve-1, in the states tests/e2e/fw.sh walks
# through.
{
  image,
  guest ? true,
  allowPing ? false,
  nodeRule ? false,
  enable ? true,
  retired ? [ ],
}:
{
  quarry = {
    inherit retired;
    nodes.quarry-pve-1 =
      if nodeRule then
        {
          firewall.rules = [
            {
              action = "DROP";
              proto = "icmp";
            }
          ];
        }
      else
        { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    firewall = {
      inherit enable;
      inputPolicy = "ACCEPT";
    }
    // (
      if guest then
        {
          aliases.e2egw = "10.99.0.1";
          ipsets.e2eadm = [ "10.77.0.0/24" ];
          groups.e2essh = [
            {
              action = "ACCEPT";
              source = "+e2eadm";
              macro = "SSH";
            }
          ];
        }
      else
        { }
    );
    guests =
      if guest then
        {
          e2e-fw-01 = {
            kind = "lxc";
            node = "quarry-pve-1";
            vmid = 206;
            inherit image;
            memoryMiB = 512;
            rootfs = {
              storage = "local";
              sizeGiB = 8;
            };
            nics = [
              {
                bridge = "vmbr1";
                mac = "02:00:00:00:02:06";
                ip = "10.99.0.26/24";
                gateway = "10.99.0.1";
              }
            ];
            tags = [ "quarry-e2e" ];
            firewall.rules = [
              { group = "e2essh"; }
            ]
            ++ (
              if allowPing then
                [
                  {
                    action = "ACCEPT";
                    proto = "icmp";
                    source = "e2egw";
                  }
                ]
              else
                [ ]
            );
          };
        }
      else
        { };
  };
}
