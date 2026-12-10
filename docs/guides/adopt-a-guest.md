# Adopt a guest

Take over a guest that exists already (made by hand or by another tool) without a change to it.
After the adoption, the guest is a quarry guest like any other.

## Before you start

- quarry is [installed](../install.md), with an API token that can read the guest.
- The guest's node and storage are in your data (`quarry.nodes`, `quarry.storage`). If the guest
  is in a pool, see [The guest is in a pool](#the-guest-is-in-a-pool) first.

## 1. Write the data from the live guest

```sh
quarry adopt pve-1/241 > hosts/web-01/proxmox.nix
quarry adopt pve-1/241 web-01 > hosts/web-01/proxmox.nix   # another name than the host name
```

`quarry adopt NODE/VMID [NAME]` reads the guest through the Proxmox API. It only reads. It prints
the guest's data as a Nix module with `origin = "adopted"`: cores, memory, disks, NICs, tags, boot
order (`startup`), pool, firewall, HA and replication. Because the data comes from the live guest, the
data and the guest agree.

The module sets only `quarry.guests.<name>`. Your data must also have the node, the storage and
(if the guest has one) the pool, as for any guest. The checks tell you what is missing.

## 2. Read the unmatched keys

Some live settings have no quarry option, for example a description, a VLAN tag on a NIC, or a
VM with no CPU type set. `quarry adopt` lists them in a comment at the top of the file and exits
3:

```nix
# quarry adopt pve-1/242: the live guest as quarry data.
# Unmatched: live keys quarry cannot express. The import plan changes or refuses them;
# change the guest (or accept the change) before adoption.
#   balloon: unset (Proxmox balloons the memory); quarry sets balloon=0
#   cpu: unset (Proxmox runs kvm64); quarry sets qemu64
```

For each line, do one of these:

- Change the guest so that quarry can express it, then run `quarry adopt` again. For the example:
  `qm set 242 --cpu kvm64 --balloon 0` (a running VM gets the CPU type at its next start).
- Accept that quarry changes it. The import plan then refuses the change (step 3): adopt first
  with the guest as it is, then make the change in a later plan.

Exit 0 means that the file has no unmatched keys.

## 3. Plan and apply

```sh
quarry plan .#proxmox
quarry apply
```

quarry writes an OpenTofu `import` block for the guest (`<node>/<vmid>`) and for each object
around it that the data names: the pool membership, the firewall options and rules, the HA
resource and rule, and the replication jobs. No seed image is uploaded. Each of these objects must
exist as the data says, or OpenTofu stops the import.

Before OpenTofu plans, quarry checks each guest it imports for the first time: the VMID must be in
use, on the node and of the kind the data says. quarry also reads the keys that bpg reads as its
default when they are unset, and refuses a guest where one of them is unset or differs from the
data: container `cores` and `swap`, VM `cpu`, `balloon` and `agent`. Proxmox runs another value
for an unset key (all cores, kvm64, ballooning), and the import plan cannot show it. Set the key on
the guest, for example `pct set 241 --cores 1 --swap 0` or `qm set 242 --cpu kvm64 --balloon 0
--agent 0`.

The plan must import and change nothing. A plan that imports an object and also changes it is
refused, with the attributes that differ. Fix the data, or the guest, and plan again.

The first import plan shows "N to change" for an unchanged guest: bpg/proxmox 0.123 leaves
settings at its defaults out of an imported guest, and its update to write them out restarts the
guest. quarry checks that these are only the provider's defaults, then plans again with them
held and shows that plan too. The second plan is the one quarry saves: "N to import, 0 to change".
After the apply, quarry writes the defaults into the state. The apply does not change or restart
the guest (see the known issues), and the next plan shows no changes.

## Check it worked

```sh
quarry plan .#proxmox    # No changes. Exit 0.
```

## Keep origin = "adopted"

Leave `origin = "adopted"` in the data. Once the guest is in the state, its import blocks do
nothing. Without it, quarry treats the guest as one it creates, and refuses it without a seed
`image`. The option `adopt` is deprecated. `adopt = true` still works for one release, with a
warning; replace it with `origin = "adopted"`.

## The guest is in a pool

The pool must be a quarry pool (`quarry.access.pools`) that quarry made already. If the guest is
not in the pool yet, the import of the membership fails. Add the guest to the pool first, as root
on a node:

```sh
pvesh set /pools/<pool> --vms <vmid>
```

A pool that quarry did not make cannot be adopted yet: quarry would try to create it.

## A VM that quarry cannot adopt yet

quarry makes every VM with q35 and OVMF (UEFI) with a 4m EFI disk. `quarry adopt` lists a VM that
differs (`machine`, `bios`, `efidisk0: unset`), and the import plan refuses it: the apply would
change the firmware or add a disk. A VM with SeaBIOS or i440fx or no EFI disk cannot be adopted
yet. Do one of these:

- Leave it out of the data. quarry does not touch a guest that is not in the data.
- Convert it first, as root on its node, then run `quarry adopt` again. For a VM with SeaBIOS the
  guest must also boot with UEFI (an EFI system partition and a UEFI boot loader), or it does not
  start after the change:

  ```sh
  qm set 242 --machine q35 --bios ovmf --efidisk0 local:1,efitype=4m
  ```

## A VM without cloud-init

A VM made without a cloud-init drive sets its own name and addresses.
`quarry adopt` writes `cloudInit = false` and NICs without `ip`, and also keeps the other things
such a VM often has as they are:

| Live | Data |
|---|---|
| no cloud-init drive, no `ipconfig` | `cloudInit = false;`, NICs without `ip` and `gateway` |
| `balloon` unset | `balloonMiB = null;` (see the known issues before a memory change) |
| a disk without `iothread` | `iothread = false;` on that disk |
| `vga: serial0` | `vga = "serial0";` |

## SSH keys of an adopted guest

Proxmox writes a guest's SSH keys only at creation and does not show them. So quarry ignores
`sshKeys` and `cloudInitUser` of an adopted guest, also after the adoption: a change to them never
reaches the guest, and quarry plan says so for each adopted guest that has keys in the data. Put
new keys into the guest yourself, for example with your deploy tool.

## Changes after adoption

Change the data and plan as for any guest, for example `memoryMiB = 1024;`. The plan shows one
in-place update. Moves, migrations, retirement and the other guards work as for a guest that
quarry created.
