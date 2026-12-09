# Known issues

- nixos-generators is deprecated; images come from nixpkgs `system.build.images` (`proxmox`, `proxmox-lxc`).
- No surveyed public repo has a full Proxmox LXC pipeline: build one guest end to end before widening the design.
- Testbed API token and SSH known_hosts live in ~/.config/quarry/testbed/ on the laptop only. Laptop reaches nxnet only via ProxyJump nixmox-gateway; port 8006 only from dev VMs or through SSH.
- The nix opentofu wrapper installs providers under registry.opentofu.org, not the registry.terraform.io address the package reports.
- OpenTofu rejects an empty resource block; prevent_destroy does not cover a resource removed from the config (quarry plan guards that).
- bpg/proxmox 0.123 adopts an existing guest when told to create one with its VMID, with no error (seen in the walkthrough). quarry plan checks VMIDs through the API for that reason.
- Proxmox stores SSH keys without a trailing newline; keys from readFile are trimmed, or a VM plans a key change forever.
- Proxmox never shrinks a disk: a VM's rootfs.sizeGiB must be at least the qcow2's virtual size.
- VM network_device is a typed list in bpg 0.123: every key must be present (null when unset), and `enabled` is deprecated.
- The VM seed qcow2 is about 2.4 GB (make-disk-image with the channel copy); the upload takes about 17 s on the testbed.
- The VM image storage needs `import` content; the testbed's `local` gets it in up.sh.
- bpg 0.123 cannot move a container volume: a new rootfs or mount storage forces a replace.
- On a node change the seed file follows the guest (upload again on the new node); the guest is migrated, not replaced.
- After a migration, the cluster resource list shows the old node for a few seconds.
- quarry plan fails while a node that holds a guest's seed file is down (OpenTofu refreshes every resource). Plan after the node returns.
- The HA e2e powers quarry-pve-2 through vector, which only the laptop reaches as root: `make e2e-ha` runs on the laptop and drives dev-02.
- A failed replication run can leave replica volumes on the target; a new job then fails with "No common base snapshot". tests/e2e/ha.sh removes them first.
- Proxmox SDN needs `source /etc/network/interfaces.d/sdn` in each node's /etc/network/interfaces. Without it, `proxmox_sdn_applier` still reports success and no vnet comes up (the testbed's install-pve.sh adds it).
- A VXLAN vnet needs `tag` (the VNI); the API error is "missing vxlan tag".
- bpg 0.123 migrates on a node change without `targetstorage`: the guest's storage IDs must exist on the target node. It then moves VM disks in a second step.
- Proxmox refuses some storage-type changes in one migration: a container zfspool subvol to a dir storage, and a VM cloud-init qcow2 on a dir storage to a zfspool. Migrate, then move the disk.
- `pct move-volume` (API `move_volume`) works on a stopped container; the provider has no such call, so quarry move makes it.
- After quarry move migrates a VM, the next plan re-uploads its seed file on the new node (as on any node change).

## bpg 0.123 imports a guest with its defaults left out
On import, bpg leaves a block out of the state when all its values are bpg's defaults (container
cpu, memory; VM agent, cpu, memory), and does not read `migrate`, the timeouts or the container
`vm_id`. The import plan therefore shows "N to change" for an unchanged guest. bpg's update of
these blocks restarts the guest (`reboot_after_update` does not stop it for a container). So
quarry's import guard accepts exactly these values (`importDefaults` in internal/plan/guard.go),
plans again with them in `ignore_changes`, and after the apply writes them into the state
(`fill.json`, `tofu state push`). bpg reads an unset container console as its defaults on every
refresh; quarry has no console option, so an adopted container keeps its console
(`ignore_changes`). bpg reads an unset VM `cpu` as qemu64, an unset `balloon` as 0, an unset
container `cores` and `swap` as 0, but Proxmox runs kvm64, balloons, gives all cores and 512 MiB
swap. The import plan cannot show these, so quarry plan reads them through the API first and
refuses an unset one (`unreadKeys`); quarry adopt lists them as unmatched. The balloon is the
exception: `balloonMiB = null` keeps `memory[0].floating` in `ignore_changes`, so an unset balloon
adopts with no change. But bpg sends the whole memory block on a memory change, with floating 0
from the state: that writes `balloon=0` and turns ballooning off. To keep it, set `balloonMiB` to
the new `memoryMiB` in the same change (Proxmox's unset balloon is the same as one at full memory).

## Node settings stay when removed from the data
Destroying `proxmox_virtual_environment_dns`, `_time`, `_hosts` or `proxmox_apt_*` only drops it
from the state; the node keeps the last values. Put the values you want back first, then remove
them. On the testbed, cloud-init writes /etc/hosts again at boot (`manage_etc_hosts`).

## A dropped upload connection leaves a seed file without state
The node can finish an upload while the client connection drops (seen as `upload: EOF` during a
pveproxy reload). The file then exists on the node but not in the state, and the next apply fails
on it. tests/e2e/foreign.sh removes its own seed files first; outside tests, delete the file by hand.

## VM roots other than ext4
make-disk-image makes only ext4 in a partition table, so xfs and btrfs seeds come from systemd-repart
(decision 0005). They boot a UKI from the ESP's fallback path until the first switch installs
systemd-boot entries; the seed's UKI stays in `/boot/EFI/Linux` as an extra boot entry. Their store
has no Nix database until the `register-nix-paths` unit runs at first boot.
