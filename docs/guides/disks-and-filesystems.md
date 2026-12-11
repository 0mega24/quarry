# Disks and file systems

Give a guest a data disk and put a file system on it.

Two layers share this work. quarry (the box) makes the disks: how many, how big, on which storage.
NixOS (the inside) puts file systems on them and mounts them. A rule of thumb: if Proxmox can
show it in the guest's Hardware tab, it is quarry's; if `mount` shows it inside, it is NixOS's.

## Before you start

- The guest is in your data ([container](new-lxc.md) or [VM](new-vm.md)).
- The storage for the disk is in `quarry.storage` and allows `rootdir` (container) or `images`
  (VM).

## Containers

A container's volumes are made and mounted by Proxmox. The storage decides the file system: ext4
on a directory or LVM storage, a ZFS dataset on a ZFS pool. Add the mount, then plan and apply.
There is nothing to set inside:

```nix
mounts."/srv/data" = { storage = "local"; sizeGiB = 2; };
```

## VM data disks

### 1. Add the disks

Each entry in `mounts` is one disk:

```nix
mounts = {
  "/srv/data" = { storage = "local"; sizeGiB = 20; slot = 1; };    # scsi1
  "/var/lib/db" = { storage = "tank"; sizeGiB = 50; slot = 2; };   # scsi2
};
```

One mount alone is slot 1. With two or more, give each its own `slot`: a mount with no slot is slot 1, and two in one slot are refused. The slot is the disk's
address in the VM; it never changes, so a new mount never moves the others. quarry refuses a plan
that would detach a disk (a mount taken out of the data, or a changed slot), because its data
would go with it.

### 2. Mount them inside

Find the disk by its stable ID and choose the file system:

```nix
# ext4 or xfs: systemd formats an empty disk on the first boot.
fileSystems."/var/lib/db" = {
  device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi2";
  fsType = "xfs";
  autoFormat = true;
};
```

`autoFormat` runs `mkfs.<fsType>` only on a disk that has no file system yet. It works for ext4,
xfs and btrfs.

### 3. Plan, apply, deploy

```sh
quarry plan .#proxmox
quarry apply
deploy .#vm-02            # the NixOS config that mounts the new disk
```

### btrfs with subvolumes

`autoFormat` makes a btrfs file system but no subvolumes. disko declares the subvolumes and their
mounts in one place. Its NixOS module writes the `fileSystems` entries; the format itself runs once,
by hand, on the new disk (`disko --mode format`, or a one-shot systemd service that runs only when
the disk is empty):

```nix
disko.devices.disk.data = {
  device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1";
  content = {
    type = "btrfs";
    subvolumes = {
      "@data" = { mountpoint = "/srv/data"; mountOptions = [ "compress=zstd" ]; };
      "@snapshots" = { mountpoint = "/srv/.snapshots"; };
    };
  };
};
```

How each disk shows to the guest (scsi, virtio or sata; a serial; cache; ssd) is in
[VM disks](vm-disks.md).

## Check it worked

On the guest:

```sh
findmnt /srv/data          # the mount, with its file system type
```

And `quarry plan .#proxmox` shows no changes.

## The VM root file system

The root disk is a copy of the seed image, so its file system is the one the image was built
with, grown to `sizeGiB` on the first boot. It is ext4 unless the guest's NixOS config sets
`quarry.vm.rootFsType = "xfs";` or `"btrfs"` (with subvolumes `@`, `@nix` and `@home`); see
[The root file system of a VM](vm-root-file-system.md).
