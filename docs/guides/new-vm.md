# Add a NixOS VM

Make a new NixOS VM on a node, from data.

A VM has its own kernel, boots with UEFI, and takes its address and keys from Proxmox cloud-init.

## Before you start

- quarry is [installed](../install.md) and `quarry plan .#proxmox` works.
- The node and the storage are in your data. The storage needs `images` (the disks) and `import`
  (the uploaded qcow2) in its `content`.
- A free VMID. `quarry plan` checks it.

## 1. Write the inside

Import quarry's VM module. It builds a qcow2 UEFI image with the QEMU guest agent, cloud-init and a
serial console:

```nix
# flake.nix
vm-02 = nixpkgs.lib.nixosSystem {
  system = "x86_64-linux";
  modules = [ quarry.nixosModules.proxmox-vm ./vm-02.nix ];
};
```

```nix
# vm-02.nix
{
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./keys/deploy.pub ];

  # quarry's data disk for /srv/data is scsi1. Formatted on the first boot.
  fileSystems."/srv/data" = {
    device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1";
    fsType = "ext4";
    autoFormat = true;
  };

  system.stateVersion = "26.11";
}
```

Do not set the host name or the network in the NixOS config: cloud-init owns them.

## 2. Write the box

```nix
quarry.guests.vm-02 = {
  kind = "vm";
  node = "pve-1";
  vmid = 304;
  cores = 2;
  memoryMiB = 2048;
  rootfs = { storage = "local"; sizeGiB = 8; };
  mounts."/srv/data" = { storage = "local"; sizeGiB = 2; };
  nics = [ {
    bridge = "vmbr1";
    mac = "02:00:00:00:03:04";
    ip = "10.99.0.33/24";
    gateway = "10.99.0.1";
  } ];
  sshKeys = [ (builtins.readFile ./keys/deploy.pub) ];
  image = quarry.lib.seedImage vm-02;
};
```

Other VM options (all VM only):

| Option | Default | Notes |
|---|---|---|
| `cloudInit` | `true` | `false`: no cloud-init drive. The NICs have no `ip`, `gateway` or `sshKeys`; the guest sets its own. |
| `balloonMiB` | `0` | The least memory the balloon leaves the guest. `0`: no balloon. `null`: keep what Proxmox has. |
| `vga` | `null` (Proxmox: `std`) | The display, for example `"serial0"`. |
| `rng` | `true` | A virtio-rng device fed from the node's `/dev/urandom`. A change needs a stop and start of the VM. |
| `nics.*.queues` | `null` (one queue) | virtio-net queues: set the vCPU count on a router or a busy server, so all vCPUs handle packets. |

## 3. Plan and apply

```sh
quarry plan .#proxmox
quarry apply
```

`quarry apply` returns when the guest agent answers, about a minute and a half after the upload
starts. See [the traced run](../deploy-trace.md).

## Check it worked

```sh
ssh root@10.99.0.33 'systemctl is-system-running; findmnt /srv/data'   # -J <node> if the guest network is behind it
quarry plan .#proxmox    # No changes. Exit 0.
```

## Things to know

- The root disk is a copy of the seed image, grown to `sizeGiB` on the first boot.
- Each mount is one more empty disk, `scsi1` and up (other buses: [VM disks](vm-disks.md)).
  NixOS formats and mounts it (above). With more than one mount, give each a `slot`; see
  [Disks and file systems](disks-and-filesystems.md).
- `quarry apply` waits for the QEMU guest agent. An image without one sets `guestAgent = false`
  ([non-NixOS VMs](non-nixos-vm.md)).
