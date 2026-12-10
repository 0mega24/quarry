# Node settings

Set a node's DNS, time zone, `/etc/hosts` and apt repositories from data.

## Before you start

- Each setting applies only when it is set. Remove it from the data and the node keeps what it has.
- The rest of the node (packages, kernel, ZFS pools, the cluster itself) is outside quarry. Proxmox
  VE is a Debian system; manage it with its own tools.

## 1. Write the settings

```nix
quarry.nodes.pve-1 = {
  dns = { domain = "lab.example"; servers = [ "10.0.0.1" ]; };
  timeZone = "Europe/Berlin";
  hosts = {
    "127.0.0.1" = [ "localhost" ];
    "10.0.0.11" = [ "pve-1.lab.example" "pve-1" ];
  };
  apt = { no-subscription = true; enterprise = false; };
};
```

- `hosts` is the whole `/etc/hosts` file, and it must name the node itself, or the cluster breaks.
- `apt` turns the standard Proxmox repositories on or off by their handle.

## 2. Plan and apply

```sh
quarry plan .#proxmox
quarry apply
```

## Check it worked

On the node:

```sh
cat /etc/resolv.conf /etc/hosts
timedatectl
```
