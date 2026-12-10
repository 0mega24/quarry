# A VM from a non-NixOS cloud image

Make a VM from a cloud image that is not NixOS, for example Debian's `genericcloud` image.

quarry seeds a VM from a qcow2 disk image. Any cloud image that runs cloud-init works. Proxmox
gives the VM its name, its addresses and SSH keys through its cloud-init drive, and the image reads
them at first boot.

## Before you start

- quarry is [installed](../install.md), and the storage allows `images` and `import`, as for a
  [NixOS VM](new-vm.md).
- The URL of a dated image build and its SHA-512 sum (from the `SHA512SUMS` file next to it).

## 1. Pin the image in Nix

The `image` option is a path. Let Nix download the image and check its hash, so the image is part
of your data and never changes without a commit:

```nix
{ pkgs, ... }:
let
  # A dated build. For a newer one, change the url and the hash (from the SHA512SUMS file
  # next to the image: `nix hash convert --hash-algo sha512 --to sri <hex>`).
  debian = pkgs.fetchurl {
    url = "https://cloud.debian.org/images/cloud/trixie/20261130-2678/debian-13-genericcloud-amd64-20261130-2678.qcow2";
    hash = "sha512-9buOhOsrmd5T84ss+q1oNkvc66zjAHI1w2dnjwO2KNGLCfwg7iFMJchabz5utM22j86ZeDN+iTnKHzXXbs+EBw==";
  };
in
{
  quarry.guests.debian-01 = {
    kind = "vm";
    node = "pve-1";
    vmid = 231;
    rootfs = { storage = "local"; sizeGiB = 8; };
    nics = [
      { bridge = "vmbr1"; mac = "02:00:00:00:02:31"; ip = "10.99.0.61/24"; gateway = "10.99.0.1"; }
    ];
    image = "${debian}";
    guestAgent = false;
    cloudInitUser = "debian";
    sshKeys = [ (builtins.readFile ./keys/admin.pub) ];
  };
}
```

Use a dated folder, not `latest`: `latest` changes, and the hash check then fails.

## 2. Set the three settings that matter

- `cloudInitUser`: the user that gets `sshKeys`. NixOS images use `root` (the default). Debian
  cloud images lock root and expect `debian`; Ubuntu expects `ubuntu`. That user has sudo.
- `guestAgent`: Proxmox's guest agent reports addresses and lets Proxmox shut the VM down cleanly.
  The OpenTofu provider waits for it after it starts the VM. Debian's cloud image does not include
  qemu-guest-agent, so set `guestAgent = false`, or the apply waits until it times out. If you
  install the agent later, set it back to `true`.
- `rootfs.sizeGiB`: at least the image's virtual size (`qemu-img info`). Proxmox grows the disk to
  this size, and cloud-init grows the file system at first boot.

## 3. Plan and apply

```sh
quarry plan .#proxmox
quarry apply
```

## Check it worked

```sh
ssh debian@10.99.0.61
quarry plan .#proxmox    # No changes. Exit 0.
```

## Things to know

- The image only seeds the VM. After the first boot, the VM's contents are yours to manage (apt,
  Ansible, and so on). A new image URL does not change an existing VM; to re-seed, retire the guest
  and create it again.
- Not supported yet: your own cloud-init user-data (packages, files, commands at first boot; a next
  step would be a snippet file on the node, through the provider's `user_data_file_id`), Windows,
  and installs from an ISO.
