# testbed

A nested Proxmox VE 9 cluster `quarry-test` on vector, for quarry's tests. Nothing here touches the
real cluster's guests: the scripts only use VMIDs 9101-9103 and check the VM name before a delete.

| Node | VMID | Address | Size |
|---|---|---|---|
| quarry-pve-1 | 9101 | 10.77.0.31 | 4 vCPU (host CPU, nested), 8 GB, 64 GB on local-zfs, 32 GB data disk |
| quarry-pve-2 | 9102 | 10.77.0.32 | same |
| quarry-pve-3 | 9103 | 10.77.0.33 | same |

- Management on `nxnet` (MTU 1450). The laptop reaches it through the `nixmox-gateway` SSH jump.
- Test guests go on `vmbr1` (10.99.0.0/24) inside each node: NAT out, no route back from the lab.
  Containers run at full speed; VMs inside the testbed run nested (slow).
- Login: `ssh -J nixmox-gateway quarry@10.77.0.31` (cloud-init user with sudo, your SSH key).
- API token (full access, testbed only): `~/.config/quarry/testbed/token`, as an `Authorization`
  header value. It never goes in git.

## Commands

| Job | Command |
|---|---|
| Build or repair (safe to run again) | `testbed/up.sh` (`NODES=1` for one node) |
| Destroy | `testbed/down.sh` |
| Shell when SSH is down | `qm terminal <vmid>` on vector (serial console), or copy `console.py` to vector to run one command through it. The `quarry` user has no password: set one with `sudo passwd quarry` while SSH still works. |

## How a node is built

1. vector downloads the Debian 13 cloud image (SHA512 checked) and creates the VM with cloud-init
   (address, your key, user `quarry`).
2. `install-pve.sh phase1`: host name and `/etc/hosts`, cloud-init off, Proxmox repo and kernel. Reboot.
3. `phase2`: `proxmox-ve`, Debian kernel removed.
4. `net`: the NIC pinned as `nic0` by MAC, `/etc/network/interfaces` with `nic0` and `vmbr1`.
   Reboot when the name or Proxmox services need it.
5. Each node gets a ZFS pool `tank` on its data disk (scsi1). Proxmox storage on top of it is
   made by quarry, from data, in the tests.
6. Node 1 creates the cluster; the others join with `pvecm add --use_ssh`. Node 1 makes the token.

## Lessons (each cost one failed run)

- grub-pc on the BIOS-booted cloud image needs its install disk preseeded (`/dev/sda`).
- cloud-init still runs apt at first boot: wait for `cloud-init status --wait`.
- The NIC name came from netplan at boot; once netplan is gone the name changes. Pin it by MAC.
- Proxmox's cloud-init data sets `manage_etc_hosts: true`, which wins over `cloud.cfg.d`: turn
  cloud-init off after the first boot.
- `systemctl is-active a b` succeeds when any one unit is active: check each unit alone.
- A hot-plugged disk does not get its `serial=` until the VM restarts: use the slot name
  (`drive-scsi1`) in /dev/disk/by-id.
