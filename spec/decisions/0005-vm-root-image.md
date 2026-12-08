# 0005: VM root file system type through the repart image builder, ext4 unchanged

Date: 2026-12-08. Status: proposed.

## Context
`quarry.nixosModules.proxmox-vm` makes the seed qcow2 with nixpkgs `virtualisation/disk-image.nix`
(make-disk-image): GPT, ESP, ext4 root labelled `nixos`, installed by nixos-install in a build VM.
Users want xfs or btrfs (with subvolumes) roots. make-disk-image refuses a partition table with any
file system other than ext4 (it needs `mkfs.ext4 -E offset`), so "make-disk-image plus fsType" is
not possible without a patch to nixpkgs.

Options:
1. make-disk-image with a new fsType: needs a nixpkgs fork. Rejected.
2. The repart image builder (`image.repart`, systemd-repart) for every VM: one code path, but every
   ext4 seed changes (no channel copy, a UKI instead of boot entries). Rejected: no need to change
   what works.
3. repart only for xfs and btrfs; ext4 keeps make-disk-image. Chosen.

## Decision
`quarry.vm.rootFsType` = `ext4` (default) | `xfs` | `btrfs`; `quarry.vm.btrfsSubvolumes` maps a
mount point to a subvolume (default `/` = `@`, `/nix` = `@nix`, `/home` = `@home`), mounted with
`compress=zstd,noatime`.

- ext4: no change. Same module, same image, same output path.
- xfs and btrfs: `image.repart` makes a raw GPT image: an ESP (vfat, 256 MiB, label `ESP`) with
  systemd-boot as the fallback loader and the system's UKI, then the root (label `nixos`, minimized
  to its contents). btrfs gets its subvolumes at build time (repart `Subvolumes=`), the store in
  `@nix`. `qemu-img convert` turns the raw image into `<baseName>.qcow2` at the top of the output,
  so `seedImage` and the `import` upload stay as they are.
- The root grows as on ext4 today: `boot.growPartition` (growpart on the root partition, the last
  one) and `autoResize` (`x-systemd.growfs`; systemd-growfs grows ext4, xfs and btrfs online). Not
  systemd-repart in the initrd: growpart already does it for ext4, and one way for all types is
  less to test.
- The image has no Nix database (repart only copies store paths). A one-shot unit at first boot
  loads `/nix-path-registration` and sets the system profile, as nixpkgs `sd-image.nix` does, so
  deploy-rs and nixos-rebuild see a normal store.

## Consequences
Existing ext4 VMs and their seeds do not change. xfs and btrfs seeds boot with a UKI on the first
boot; the first `nixos-rebuild` or deploy-rs switch installs systemd-boot entries as usual. Two image
builders to keep: each type has an e2e image build (`.#e2e-vm-image{,-xfs,-btrfs}`) and the
`tests/e2e/rootfs.sh` boot test.
