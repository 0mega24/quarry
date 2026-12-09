# quarry design

quarry turns Nix data about a Proxmox cluster into an OpenTofu configuration for the bpg/proxmox
provider, and runs plan and apply on it. Decisions: spec/decisions/. Tasks: bd (M1-M6).

## Scope

| Layer | In quarry | Through |
|---|---|---|
| Guests: LXC and VMs, disks, NICs, cloud-init, start order, pools, tags | yes | `container`, `vm` resources |
| Guest images (NixOS `proxmox-lxc` tarball; qcow2 from `quarry.nixosModules.proxmox-vm`) | yes | `file` upload through the API (`vztmpl`, `import`) |
| Cluster: storage, SDN, users/roles/ACLs/tokens, firewall, HA, backup jobs, metrics | yes | cluster resources |
| Node: bridges, bonds, VLANs, DNS, hosts, time, apt repos, ZFS disks, PCI mappings | yes; plan-only on a real cluster until proven on the testbed | node resources, `network_applier` |
| Node OS outside the API (packages, kernel flags, `/etc`) | no | out of scope |

## Data flow

```
consumer modules ──► lib.evaluate ──► { errors, tofu }
                     (schema.nix)      errors: checks.nix, a list of strings naming guest and field
                                       tofu:   tofu.nix, OpenTofu JSON (main.tf.json)
quarry plan  ── nix eval ──► main.tf.json ──► tofu init + plan -out ──► saved plan
quarry apply ── tofu apply <saved plan>
```

`lib.plan` is `lib.evaluate` that throws when `errors` is not empty, so a bad file never reaches
OpenTofu.

## Rules

- Plan before apply; apply takes only a saved plan.
- A guest is destroyed only when its name is in `quarry.retired`. `prevent_destroy` blocks
  replacement while the guest is in the data; `quarry plan` reads the saved plan and refuses any
  guest deletion not listed (OpenTofu's guard does not cover a resource removed from the config).
- A guest image only seeds a new guest. After creation the inside belongs to deploy-rs (or a
  similar tool): quarry ignores later image changes, so a NixOS config change never replaces a
  guest. To re-seed, retire the guest and create it again.
- `quarry plan` refuses to create a guest whose VMID is in use in the cluster. The provider
  otherwise takes over the existing guest without an error.
- A VM disk is copied from the uploaded qcow2 with `import_from` (API only, no SSH to the node).
  Data volumes of a VM are more disks, `<bus><slot>` (rootfs is slot 0); the guest's NixOS mounts
  them. A VM with more than one mount names each mount's slot, so a new mount never takes the
  number of another. Each disk chooses its bus (scsi, virtio, sata), serial, format, cache and ssd
  flag; the defaults give the same disks as before. A root disk not on scsi is the boot disk
  (`boot_order`). `quarry plan` refuses a plan that detaches a disk from an existing VM (a removed
  mount, or a changed bus or slot): the data on it would go.
- A VM can run any qcow2 cloud image with cloud-init, not only NixOS: the image is still a path,
  so a pinned `pkgs.fetchurl` defines it in Nix. `cloudInitUser` gets `sshKeys`; `guestAgent =
  false` for an image without qemu-guest-agent (the provider waits for the agent otherwise).
  `cpuType` sets the QEMU CPU type (`host` for nested KVM); null keeps the Proxmox default.
- A VM's root is ext4, xfs or btrfs (`quarry.vm.rootFsType` in the guest's NixOS config). ext4
  comes from make-disk-image as before; xfs and btrfs from the repart image builder (decision 0005).
  Every type grows to the VM disk at boot (growpart, then systemd-growfs).
- Every storage a guest names is in `quarry.storage`, on the guest's node, with the content the
  guest needs (lxc: `rootdir`, `vztmpl`; vm: `images`, `import`). quarry creates the storages that
  are not `external` (dir, NFS, ZFS pool) before the guests that use them.
- A new `node` migrates the guest (a running container restarts). A new disk storage moves that
  VM disk. Two moves the provider cannot make go through `quarry move`: a container volume on a
  new storage (the provider would replace the container), and a VM on a new node and new storage
  at once (the provider migrates without a target storage). quarry plan reads the refreshed state,
  saves the moves in moves.json with the config's sha256 and stops; quarry move makes them through
  the API (a running container is stopped while its volume moves); then plan again. A target
  storage must exist first, and one storage cannot go to two places in one migration.
- `replicateTo` makes one ZFS replication job per target node. Every disk of the guest must be on a
  `zfspool` storage that the target has.
- `ha` puts the guest under the HA manager, with a node-affinity rule when `ha.nodes` is set.
  Proxmox then owns where the guest runs: `node` is only where it is created, and a failover is
  no change for quarry. Replication jobs keep the direction Proxmox gives them after a failover.
- The firewall is data: the cluster switch and policies (only when `firewall.enable` is set),
  aliases, IP sets, security groups, cluster rules, each node's rules, and each guest's own
  policies and rules. A
  guest with a firewall gets the firewall flag on its NICs. Rules that name a group or IP set are
  checked.
- Node settings are data, each one only when set: DNS (at most 3 servers), time zone, the whole
  /etc/hosts (it must name the node), and standard apt repositories on or off by handle. Removing
  one from the data leaves the node as it is.
- Access is data (`quarry.access`): roles, groups, users, ACLs and pools; a guest names its pool.
  An ACL names one user or one group; its role is built in or declared. No passwords and no API
  tokens: both are secrets that would land in the Nix store or the state, so they wait for the
  same decision as PBS. A user logs in through another realm or gets a password by hand.
- Backup jobs are data (`quarry.backups`): schedule, storage, guests by name or all, mode,
  compression, retention. The storage must allow backup content. PBS storage waits for a decision
  on how its password reaches the provider without the Nix store.
- Existing objects are adopted with import blocks; adoption must plan zero changes. A guest with
  `origin = "adopted"` gets import blocks for itself and the pool membership, firewall, HA and
  replication objects the data names; it has no seed image and no `import_from`, and its keys
  (written only at creation) are ignored. `quarry adopt NODE/VMID` writes the data from the live
  guest and lists the live keys quarry cannot express (exit 3). `quarry plan` checks that each
  guest to import exists on the data's node with the data's kind, and refuses an import that also
  changes the object.
- Node interfaces quarry names (`nodes.<n>.network`: bridges, bonds, VLANs) are created and changed
  by it; the others (vmbr0, the NICs) stay as they are. A plan that changes node interfaces and
  guests together is refused: apply the network change alone first.
- SDN zones (simple, vlan, vxlan), vnets and subnets are data. One SDN apply runs after any change
  to them, and guests on a vnet are made after it. A guest NIC names a vnet as its bridge; the
  vnet's zone must be on the guest's node.
- Provider settings come from the environment (`PROXMOX_VE_ENDPOINT`, `PROXMOX_VE_API_TOKEN`,
  `PROXMOX_VE_INSECURE`), never from the data.

## Tests

| Kind | Where | What |
|---|---|---|
| Schema checks | `tests/fixtures/bad/*.nix`, `make test` | each file names the error it must produce (`# expect: ...`) |
| Generation | `tests/fixtures/good/*.nix` + `tests/golden/*.json`, `make test` | generated JSON equals the golden file (`UPDATE=1` rewrites it) |
| End to end | `tests/e2e/*.sh`, `make e2e` on dev-02 (adoption: `adopt.sh`) | plan, apply, no takeover of a used VMID, check, plan shows no change, refused removal, retire, destroy on the testbed |
