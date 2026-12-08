# Progress

- 2026-12-07: skeleton: README with the planned layout, AGENTS.md, Makefile, flake dev shell (opentofu), decision 0001, bd epics.
- 2026-12-07: testbed: 3-node nested PVE 9 cluster quarry-test on vector (VMIDs 9101-9103, 10.77.0.31-33), up.sh rerun proven idempotent.
- 2026-12-07: M1 merged: NixOS LXC from Nix data through a saved plan; make test 9/9; make e2e green on dev-02 against the testbed.
- 2026-12-07: walkthrough example + recorded deck; M2 (minimal) on branch m2-vm: NixOS VMs from a qcow2 seed (UEFI, cloud-init, data disks), VMID takeover guard, key trimming; make test 12/12, make e2e (lxc + vm) green on dev-02.
- 2026-12-07: CLI rewritten in Go with cobra (branch go-cli, on m2-vm); same commands, exit codes and guards; go test + make test green; make e2e (lxc + vm) green on dev-02 with the Go binary.
- 2026-12-08: M3 storage, moves, replication and HA (branch m3-storage-ha): storage pools as checked data, migrate on node change, vm disk move, ZFS replication jobs, HA resource and node-affinity rule; e2e lxc, vm and ha green on the testbed.
- 2026-12-08: dev shell without cgo (go test works on dev-02); testbed nodes source the sdn network file; Proxmox API probe on the testbed (SDN VXLAN, node network, backup job, volume move, migrations across storage types), findings in known-issues.
- 2026-12-08: M4 step 1, networks as data (branch m4-network): SDN zones, vnets, subnets; node bridges, bonds, VLANs; guard against node network and guest changes in one plan; e2e net green.
- 2026-12-08: M4 step 2, backup jobs as data (branch m4-backup); e2e lxc and vm check the job; the e2e run check waits for the cluster list.
- 2026-12-08: M4 step 3, quarry move (branch m4-moves): container volume moves and VM migrations onto other storage through the API, found by plan from the refreshed state; e2e lxc and vm green.
- 2026-12-08: M4 step 4, firewall as data (branch m4-firewall); e2e fw: DROP stops ping, an ICMP rule lets it in.
- 2026-12-08: M4 step 5, access as data (branch m4-access): roles, groups, users, ACLs, pools; resource names replace @; e2e access green. Tokens and passwords wait for the secrets decision.
- 2026-12-08: M4 review fixes for quarry move (Codex, 3 high and 1 medium); M4 merged into main. Node DNS, time zone, hosts and apt repositories as data (branch m4-node); e2e node green.
- 2026-12-08: node settings merged. Node firewall rules and switch as data (branch m4-node-fw); e2e fw: a node rule drops ping to the node. Decision 0004 (secrets) proposed.
- 2026-12-08: M7 A: VM data disk slots are pinned (required with more than one mount); plan refuses to detach VM disks; e2e vm step 3b.
- 2026-12-08: bd quarry-2se.13.4 (branch vm-foreign-nested): cpuType, guestAgent, cloudInitUser for VMs; e2e foreign: a pinned Debian 13 cloud image logs in as debian, a host-CPU NixOS VM has /dev/kvm and vmx.
- 2026-12-08: VM disk options (branch vm-disk-options, bd quarry-2se.13.2): bus, serial, format, cache and ssd per disk, boot order for a root not on scsi; e2e disks.
- 2026-12-08: VM root file system type (branch vm-root-fs, bd quarry-2se.13.3): quarry.vm.rootFsType ext4|xfs|btrfs, xfs and btrfs through the repart image; decision 0005 proposed.
