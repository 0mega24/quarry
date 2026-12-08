# The root file system of a VM

A quarry VM starts from a seed disk image that Nix builds from the guest's NixOS config, with
`quarry.nixosModules.proxmox-vm` imported. By default its root is ext4. You can choose xfs or btrfs
instead.

## Choose the type

In the guest's NixOS config:

```nix
{
  imports = [ quarry.nixosModules.proxmox-vm ];
  quarry.vm.rootFsType = "btrfs"; # "ext4" (default), "xfs" or "btrfs"
}
```

The quarry data does not change: the guest's `image` is still the qcow2 of that NixOS system
(`quarry.lib.seedImage nixos`), and `rootfs.sizeGiB` is still the VM disk size.

## btrfs subvolumes

A btrfs root has these subvolumes by default, each mounted with `compress=zstd,noatime`:

| Mount point | Subvolume |
|---|---|
| `/` | `@` |
| `/nix` | `@nix` |
| `/home` | `@home` |

To change them, set the whole map. `/` must be in it:

```nix
quarry.vm.btrfsSubvolumes = {
  "/" = "@";
  "/nix" = "@nix";
  "/home" = "@home";
  "/var/log" = "@log";
};
```

## What happens at the first boot

1. Proxmox copies the seed image into the VM disk, at the size of `rootfs.sizeGiB`.
2. The VM boots with UEFI. growpart grows the root partition to the end of the disk, and
   systemd-growfs grows the file system into it (ext4, xfs and btrfs alike).
3. cloud-init sets the host name, the addresses and root's SSH keys from the Proxmox settings.

## Things to know

- The type is for new guests only. quarry never re-seeds a guest: to change the type of an existing
  VM, retire it and create it again (and move the data first).
- An ext4 seed is made the same way as before (nixpkgs make-disk-image). xfs and btrfs seeds are made
  with systemd-repart, because make-disk-image can only make ext4. The xfs and btrfs seeds boot
  a unified kernel image until the first deploy-rs or `nixos-rebuild switch` installs the normal
  systemd-boot entries.
- To look inside a VM without SSH, use the guest agent on the node, for example:
  `qm guest exec <vmid> -- /run/current-system/sw/bin/findmnt /`.
