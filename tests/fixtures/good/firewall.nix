# The firewall as data: the cluster switch, an alias, an IP set, a security group, a cluster rule,
# and a container that drops what its rules do not allow.
{
  quarry = {
    nodes.pve-1.firewall.rules = [
      {
        action = "ACCEPT";
        source = "+admins";
        macro = "SSH";
      }
      { group = "web"; }
    ];
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    firewall = {
      enable = true;
      inputPolicy = "ACCEPT";
      aliases.gateway = "10.99.0.1";
      ipsets.admins = [
        "10.77.0.0/24"
        "192.168.1.10"
      ];
      groups.web = [
        {
          action = "ACCEPT";
          proto = "tcp";
          dport = "80,443";
          comment = "web";
        }
      ];
      rules = [
        {
          action = "ACCEPT";
          source = "+admins";
          proto = "tcp";
          dport = "8006";
        }
      ];
    };
    guests.a = {
      kind = "lxc";
      node = "pve-1";
      vmid = 201;
      rootfs = {
        storage = "local";
        sizeGiB = 8;
      };
      nics = [
        {
          bridge = "vmbr1";
          ip = "dhcp";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-image/seed";
      firewall = {
        inputPolicy = "DROP";
        rules = [
          { group = "web"; }
          {
            action = "ACCEPT";
            source = "+admins";
            macro = "SSH";
          }
          {
            action = "ACCEPT";
            proto = "icmp";
            source = "gateway";
          }
        ];
      };
    };
  };
}
