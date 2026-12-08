# Box and inside

Every guest has two halves, and quarry owns only one of them.

| | The box | The inside |
|---|---|---|
| What | The guest as Proxmox sees it: node, VMID, cores, memory, disks, network cards, cloud-init address and keys, firewall, HA | The operating system: packages, services, users, file systems, mounts |
| Written in | quarry data (`cluster.nix`, or `hosts/<guest>/proxmox.nix`) | The guest's NixOS config (`hosts/<guest>/default.nix`) |
| Changed by | `quarry plan` and `quarry apply` | deploy-rs (or `nixos-rebuild --target-host`) |
| Talks to | the Proxmox API | the guest, over SSH |

## The seed image

The two halves meet once, when a guest is created. The guest's NixOS config is built into a seed
image: a container tarball, or a qcow2 disk image for a VM. quarry uploads it and creates the guest
from it, so the guest's first boot already runs your NixOS config.

After that, quarry ignores the image. If you change the NixOS config, the image changes too, but
quarry's plan shows no change: OpenTofu is told to ignore the image after creation. That is on
purpose. Otherwise every package update would replace the guest and lose its data.

To change the inside, deploy it:

```sh
deploy .#web-01      # builds the new system, copies it over SSH, switches, rolls back if SSH breaks
quarry plan .#proxmox  # still "No changes"
```

To start a guest again from a fresh image, retire it and create it again (see
[Retire a guest](guides/retire-a-guest.md)).

## Where the line falls for disks

A VM's data disk is a good example. quarry makes the disk: its size, its storage, its slot. The
guest's NixOS config decides what is on it: the partition table, the file system (ext4, xfs,
btrfs), btrfs subvolumes, the mount point and the mount options.
[Disks and file systems](guides/disks-and-filesystems.md) shows both halves for each case.

A container is the exception. It has no disk of its own: Proxmox makes its file system (ext4 on
directory storage, a ZFS dataset on a ZFS pool), so for containers the storage choice in the quarry
data decides the file system.

## Why split it this way

- **Nothing is replaced by accident.** The box changes only through a plan you read; the inside
  changes through NixOS generations you can roll back.
- **One tool for each job.** OpenTofu is good at the API and at state; NixOS is good at the
  operating system. Neither does the other's job.
- **The same NixOS config works anywhere.** A guest's `default.nix` is ordinary NixOS. It does not
  care whether the box came from quarry, from the Proxmox web UI or from another hypervisor.
