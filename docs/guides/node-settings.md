# Node settings

Some settings of each Proxmox node are data:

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

- Each setting applies only when it is set. Remove it from the data and the node keeps what it has.
- `hosts` is the whole `/etc/hosts` file, and it must name the node itself, or the cluster breaks.
- `apt` turns the standard Proxmox repositories on or off by their handle.

The rest of the node (packages, kernel, ZFS pools, the cluster itself) is outside quarry. Proxmox
VE is a Debian system; manage it with its own tools.
