# Firewall

Filter traffic to the nodes and the guests with the Proxmox firewall, from data.

The Proxmox firewall has three levels: the cluster, each node, and each guest. All three are data.

## Before you start

- Know from where you work (the address of your machine or network). Before you set
  `inputPolicy = "DROP"` on a node, allow SSH and port 8006 from there.

## 1. Write the rules

```nix
quarry.firewall = {
  enable = true;                         # the cluster switch
  inputPolicy = "ACCEPT";
  aliases.gateway = "10.99.0.1";
  ipsets.admins = [ "10.77.0.0/24" "192.168.1.10" ];
  groups.web = [ { action = "ACCEPT"; proto = "tcp"; dport = "80,443"; } ];
  rules = [ { action = "ACCEPT"; source = "+admins"; proto = "tcp"; dport = "8006"; } ];
};

quarry.nodes.pve-1.firewall.rules = [
  { action = "ACCEPT"; source = "+admins"; macro = "SSH"; }
];

quarry.guests.web-01.firewall = {
  inputPolicy = "DROP";
  rules = [
    { group = "web"; }
    { action = "ACCEPT"; source = "+admins"; macro = "SSH"; }
  ];
};
```

- `+name` is an IP set; a bare name is an alias. quarry checks that both exist.
- A rule is either an `action` with match fields, or a `group` that pulls in a security group.
- A guest with a `firewall` gets the firewall flag on its network cards; without it, Proxmox does
  not filter that guest.

## 2. Plan and apply

```sh
quarry plan .#proxmox
quarry apply
```

## Check it worked

- From an address in `admins`, SSH to the guest works; from another address it does not.
- `quarry plan .#proxmox` shows no changes.

## Things to know

The firewall inside a NixOS guest (`networking.firewall`) is a second, separate wall. Both apply.
