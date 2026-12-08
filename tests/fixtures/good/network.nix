# Networks as data: a bond and a VLAN-aware bridge on one node, a VLAN on it, and SDN: a VXLAN zone
# across the nodes with one vnet and subnet, and a simple zone. One container on the vnet.
{
  quarry = {
    nodes = {
      pve-1.network = {
        bonds.bond0 = {
          slaves = [
            "eno1"
            "eno2"
          ];
          mode = "802.3ad";
        };
        bridges.vmbr2 = {
          ports = [ "bond0" ];
          vlanAware = true;
          mtu = 9000;
        };
        vlans."vmbr2.30" = {
          interface = "vmbr2";
          tag = 30;
          address = "10.30.0.11/24";
        };
      };
      pve-2 = { };
    };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "rootdir"
        "vztmpl"
      ];
    };
    sdn = {
      zones = {
        vx = {
          type = "vxlan";
          peers = [
            "10.77.0.31"
            "10.77.0.32"
          ];
          mtu = 1400;
        };
        lab = {
          type = "simple";
          nodes = [ "pve-1" ];
        };
      };
      vnets.apps = {
        zone = "vx";
        tag = 10042;
        subnets."10.250.0.0/24" = {
          gateway = "10.250.0.1";
          snat = true;
        };
      };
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
          bridge = "apps";
          ip = "dhcp";
        }
      ];
      image = "/nix/store/00000000000000000000000000000000-image/seed";
    };
  };
}
