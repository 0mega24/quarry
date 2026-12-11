# Checks and guards

quarry stops a bad change at three points. The earlier, the cheaper.

## 1. Types (while Nix reads the data)

Every option has a type: `vmid` is a number from 100 up, `ip` is `"dhcp"` or an address with a
prefix, `kind` is `"lxc"` or `"vm"`, and so on. A wrong value stops the build with a message that
names the option. See the [option reference](options-intro.md).

## 2. Checks (before OpenTofu runs)

These look at several options together. quarry reports all of them at once.

| Area | quarry refuses |
|---|---|
| Nodes | a guest, storage, SDN zone or HA rule that names a node not in `quarry.nodes` |
| Uniqueness | two guests with the same VMID, MAC address or static IP address |
| Storage | a guest disk on a storage that is not in `quarry.storage`, not on the guest's node, or does not allow that content (`rootdir`, `images`, `vztmpl`, `import`); a storage of a type without its required fields (NFS needs `server` and `export`, ZFS needs `pool`, directory needs `path`) |
| Mounts | a mount path that is not absolute; a VM with more than one mount where a mount has no `slot`; two disks on the same bus and slot; a slot over the bus limit |
| VM options | disk bus, serial, format, cache or ssd on a container; a disk format on block storage; ssd on virtio; disk `iothread` or `cpuType`, `guestAgent`, `rng`, `cloudInitUser`, `cloudInit`, `balloonMiB` or `vga` on a container; NIC `queues` on a container |
| Replication and HA | a replication target that is the guest's own node or not a known node; a replicated disk that is not on ZFS, or on a ZFS storage the target does not have |
| SDN | a zone or vnet ID longer than 8 characters; a VLAN zone without a bridge; a VXLAN zone without peers; a vnet in an unknown zone, or without a tag in a VLAN or VXLAN zone; a guest NIC on a vnet whose zone is not on the guest's node |
| Firewall | a rule that names a security group or IP set that does not exist; a rule with neither an action nor a group |
| Access | a user ID without `@realm`; a user in an unknown group; an ACL that names both a user and a group, or an unknown group; an ACL role that is neither built in nor declared; a guest in an unknown pool |
| Adoption | a guest without `image` that does not have `origin = "adopted"` |
| NIC addresses | a container NIC or a cloud-init VM NIC without `ip`; `ip`, `gateway` or `sshKeys` on a VM with `cloudInit = false` |
| Backups | a backup job with neither guests nor `all`; a guest or storage that does not exist; a storage that does not allow backups |
| Node settings | more than 3 DNS servers; an `/etc/hosts` that does not name the node; an apt repository that is not a standard one |

## 3. Guards (after OpenTofu plans)

These read the saved plan, because only the plan knows what OpenTofu is about to do.

| Guard | Why |
|---|---|
| A guest is destroyed or replaced only if its name is in `quarry.retired` | A guest removed from the data by mistake would be destroyed with its disks. |
| A new guest may not use a VMID that is in use in the cluster | The provider would take the existing guest over without an error. |
| A plan may not detach a disk from an existing VM | A removed mount, or a changed bus or slot, detaches the disk, and its data goes with it. |
| Node network changes and guest changes are planned apart | Reloading a node's network can cut it off while guests are made on it. |
| An adopted guest that is not in the state yet must exist: its VMID in use, on the data's node, of the data's kind | Otherwise the data names another guest, or none. This check runs before OpenTofu plans. |
| An adopted guest that is not in the state yet must have container `cores` and `swap`, or VM `cpu`, `balloon` and `agent`, set as the data says | bpg reads these as its defaults when unset, so the import plan cannot show a difference. This check runs before OpenTofu plans. |
| A plan that imports an object may not also change or replace it (bpg's defaults in an update excepted) | A mistake in the data would reach the live guest in the same apply as the import. |
| Moves the provider cannot make go through `quarry move` first | The provider would replace a container to move its volume, or migrate a VM without its storage change. |

Each refusal says what to do next: retire the guest, choose another VMID, keep the slot, apply the
network change alone, fix the adopted guest's data, or run `quarry move`.
