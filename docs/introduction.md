# What quarry is

quarry makes Proxmox guests (containers and virtual machines) from a description written in Nix.
You write down what you want: which node, how many cores, which disks on which storage, which
network. quarry checks the description, shows you exactly what it will change on the cluster, and
makes the change only when you say so.

It is built for a homelab or small cluster that is already managed with NixOS, where every machine
is a file in a git repository. quarry brings the Proxmox side into the same repository.

## What it does

- **Guests.** NixOS containers and VMs, with their disks, network cards, addresses, SSH keys, CPU,
  memory, start order, tags and pools. VMs boot with UEFI from an image that Nix builds.
- **Adopted guests.** A guest that exists already gets `origin = "adopted"` and is planned until
  the plan shows no change. This includes VMs without cloud-init, with their own balloon, disk
  `iothread` and `vga`. See [Adopt a guest](guides/adopt-a-guest.md).
- **The cluster around them.** Storage pools (directory, NFS, ZFS), software-defined networks
  (simple, VLAN and VXLAN zones), node bridges, bonds and VLANs, the firewall, users and access
  rights, backup jobs, ZFS replication, high availability, and node settings (DNS, time zone,
  `/etc/hosts`, apt repositories).
- **Safe changes.** Every change goes through a saved plan. quarry refuses plans that would destroy
  a guest you did not retire, take over a guest that already uses a VMID, detach a disk with data on
  it, or change a node's network in the same step as the guests on it.
- **Moves.** Change a guest's node or storage in the data, and quarry migrates it or moves its
  disks, including the moves that OpenTofu cannot make by itself.

## What it does not do

quarry makes the *box*: the guest as Proxmox sees it. It does not manage what runs *inside* the
guest after the first boot. That is the guest's own NixOS configuration, which you update with
deploy-rs (or any other NixOS deploy tool). [Box and inside](box-and-inside.md) explains the split,
and why it keeps a configuration change from ever replacing a guest.

quarry also does not install anything on the Proxmox nodes. It talks only to the Proxmox API, with
one API token.

## Where to go next

- [Install](install.md): add quarry to your flake and get the command.
- [How it works](how-it-works.md): the path from a Nix file to a running guest.
- [Your first guests](first-guests.md): one container and one VM, from an empty folder.
- [A deploy, traced](deploy-trace.md): one real VM deploy with every API call and its time.
- The guides, for each thing you may want to do; the [option reference](reference/options-intro.md)
  for every setting.
