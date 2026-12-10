# Networks

Connect guests to a network: a node bridge, a node's own bonds and VLANs, or an SDN vnet across
nodes.

## Before you start

- The bridge a guest uses exists on its node, or is in the data (below).
- For a node network change: console access to the node, in case the change cuts it off.

## 1. Give a guest its network cards

```nix
nics = [
  { bridge = "vmbr1"; mac = "02:00:00:00:03:01"; ip = "10.99.0.30/24"; gateway = "10.99.0.1"; }
  { bridge = "apps"; ip = "dhcp"; }     # an SDN vnet (step 3) is a bridge too
];
```

Give each card a fixed `mac` (a locally administered one starts with `02:`). quarry refuses two
guests with the same MAC or the same static address.

## 2. Set the node's own network (optional)

Bonds, bridges and VLAN interfaces of a node are data too:

```nix
quarry.nodes.pve-1.network = {
  bonds.bond0 = { slaves = [ "eno1" "eno2" ]; mode = "802.3ad"; };
  bridges.vmbr2 = { ports = [ "bond0" ]; vlanAware = true; mtu = 9000; };
  vlans."vmbr2.30" = { interface = "vmbr2"; tag = 30; address = "10.30.0.11/24"; };
};
```

A change here reloads the node's network, which can cut the node off. So quarry plans node network
changes alone: if a plan has both, it refuses and asks you to apply the network first. Keep the
interface that carries the management address out of the data, or change it from the console.

## 3. Make an SDN network across nodes (optional)

A zone says how traffic crosses nodes; a vnet is a bridge that guests use, on every node of its
zone.

```nix
quarry.sdn = {
  zones.vx = { type = "vxlan"; peers = [ "10.77.0.31" "10.77.0.32" ]; mtu = 1400; };
  vnets.apps = {
    zone = "vx";
    tag = 10042;
    subnets."10.250.0.0/24" = { gateway = "10.250.0.1"; snat = true; };
  };
};
guests.a.nics = [ { bridge = "apps"; ip = "dhcp"; } ];
```

Zone types: `simple` (on one node), `vlan` (a tag on a bridge), `vxlan` (a tunnel
between the peers). Zone and vnet names have at most 8 characters.

## 4. Plan and apply

```sh
quarry plan .#proxmox
quarry apply
```

## Check it worked

```sh
ssh root@10.99.0.30 ip -brief address      # inside the guest: the address on each card
quarry plan .#proxmox                      # No changes. Exit 0.
```
