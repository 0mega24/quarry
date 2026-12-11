# VM disks

Choose how each VM disk shows to the guest (bus, slot, serial, cache), and find it in the guest.

A quarry VM has one root disk (`rootfs`) and one more disk for each entry in `mounts`.

## Before you start

- The VM is in your data ([Add a NixOS VM](new-vm.md)).
- Choose the bus when you create the disk. A later change of bus or slot is refused (see the end of
  this page).

## 1. Choose the bus and slot

Proxmox names a VM disk by its bus and a number, such as `scsi0` or `virtio1`. In quarry:

- `bus` is `scsi` (the default), `virtio` or `sata`.
- `slot` is the number. The root disk is always slot 0. A mount with no slot is slot 1, so give each
  mount its own slot when the VM has more than one.
- Each bus has a limit: sata 0-5, virtio 0-15, scsi 0-30.
- Two disks cannot use the same bus and slot. Two disks can use the same slot on different buses
  (`virtio1` and `sata1`).

When the root disk is not on scsi, quarry tells Proxmox to boot from it.

## 2. Set the other options

| Option | Values | Default | Notes |
|---|---|---|---|
| `serial` | up to 20 of `A-Z a-z 0-9 _ -` | none | The serial the guest sees. |
| `format` | `raw`, `qcow2` | the provider's | Only on file based storage (`dir`, `nfs`), not on `zfspool`. |
| `cache` | `none`, `writethrough`, `writeback`, `directsync`, `unsafe` | Proxmox's (`none`) | The QEMU cache mode. |
| `ssd` | `true`, `false` | `false` | Shows the disk as an SSD. Not on virtio. |
| `iothread` | `true`, `false` | `true` | Gives the disk its own IO thread. sata has none. `false` for an adopted disk that has none. |

All of these options are for VMs only. quarry refuses them on a container.

## 3. Find the disk in the guest

Do not use `/dev/vdb` or `/dev/sdb`: the kernel can give the names in a different order. Use a
name under `/dev/disk/by-id`:

- virtio with a serial: `/dev/disk/by-id/virtio-<serial>`.
- scsi: `/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi<slot>`.

Example: a data disk on virtio, mounted by NixOS.

```nix
# quarry data (hosts/<guest>/proxmox.nix)
mounts."/srv/data" = {
  storage = "local";
  sizeGiB = 20;
  bus = "virtio";
  slot = 1;
  serial = "data";
};

# the guest's NixOS config
fileSystems."/srv/data" = {
  device = "/dev/disk/by-id/virtio-data";
  fsType = "xfs";
  autoFormat = true;
};
```

Then `quarry plan .#proxmox`, `quarry apply`, and deploy the NixOS config.

## Check it worked

On the guest:

```sh
ls -l /dev/disk/by-id/     # virtio-data, or scsi-0QEMU_QEMU_HARDDISK_drive-scsi<slot>
findmnt /srv/data
```

## Changes to an existing disk

A new `bus` or `slot` gives the disk a new interface. The provider would detach the old disk and
make a new, empty one, so `quarry plan` refuses the change ("refusing to detach VM disks").
quarry has no command for a bus change yet: keep the bus a disk was created with.
