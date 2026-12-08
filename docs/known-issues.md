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
