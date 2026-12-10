# Add a NixOS container

Make a new NixOS container (LXC) on a node, from data.

A container shares the node's kernel. It starts in a second or two and uses little memory. Use it
for services; use a [VM](new-vm.md) when the guest needs its own kernel, its own file systems, or
nested virtualisation.

## Before you start

- quarry is [installed](../install.md) and `quarry plan .#proxmox` works.
- The node and the storage are in your data (`quarry.nodes`, `quarry.storage`). The storage needs
  `rootdir` (for the disks) and `vztmpl` (for the uploaded image) in its `content`.
- A free VMID. `quarry plan` checks it.

## 1. Write the inside

An ordinary NixOS module, plus the Proxmox container profile from nixpkgs:

```nix
# flake.nix
web-02 = nixpkgs.lib.nixosSystem {
  system = "x86_64-linux";
  modules = [
    "${nixpkgs}/nixos/modules/virtualisation/proxmox-lxc.nix"
    ./web-02.nix
  ];
};
```

```nix
# web-02.nix
{
  services.openssh.enable = true;
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./keys/deploy.pub ];
  system.stateVersion = "26.11";
}
```

## 2. Write the box

```nix
quarry.guests.web-02 = {
  kind = "lxc";
  node = "pve-1";
  vmid = 303;                       # free in the cluster; quarry plan checks
  cores = 1;
  memoryMiB = 1024;
  rootfs = { storage = "local"; sizeGiB = 8; };
  mounts."/srv/data" = { storage = "local"; sizeGiB = 2; };
  nics = [ {
    bridge = "vmbr1";
    mac = "02:00:00:00:03:03";      # fixed, so DHCP reservations and ARP caches stay right
    ip = "10.99.0.32/24";
    gateway = "10.99.0.1";
  } ];
  sshKeys = [ (builtins.readFile ./keys/deploy.pub) ];
  image = quarry.lib.seedImage web-02;
};
```

## 3. Plan and apply

```sh
quarry plan .#proxmox    # Plan: 2 to add (the seed tarball, the container)
quarry apply
```

## Check it worked

```sh
ssh root@10.99.0.32 'systemctl is-system-running; findmnt /srv/data'   # -J <node> if the guest network is behind it
quarry plan .#proxmox    # No changes. Exit 0.
```

## Things to know

- The root and each mount are Proxmox volumes. A mount appears in the container at its path,
  already mounted: the NixOS config does not mention it.
- The file system of each volume is what the storage gives: ext4 on a directory or LVM storage,
  a ZFS dataset on a ZFS pool. You cannot choose xfs or btrfs for a container.
- The address, gateway and keys come from Proxmox, at each start.
