# Brief 0001: VM disk options (bd quarry-2se.13.2)

## Goal
Let `rootfs` and each mount of a VM choose its bus, serial, format, cache and ssd flag, so a disk
can be virtio-blk and be found in the guest by a stable name.

## Files to read
`lib/schema.nix` (guest `rootfs`, `mounts`; `slot` is new on this branch), `lib/checks.nix`
(storage and mount checks), `lib/tofu.nix` (the VM `disk` list, `vmMounts`), `internal/plan/guard.go`
(`droppedDisks`) and `move.go` (`vmStoragePairs` keys on the interface), `tests/fixtures/good/vm.nix`,
`tests/fixtures/good/vm-slots.nix`, `tests/e2e/vm.sh`, `tests/e2e/fleet.nix`, `flake.nix` (e2e images).

## Design (follow it; do not redesign)
- Options on `rootfs` and on each mount, all VM only:
  `bus` enum scsi|virtio|sata (default scsi); `serial` nullOr str; `format` nullOr enum raw|qcow2;
  `cache` nullOr enum none|writethrough|writeback|directsync|unsafe; `ssd` bool (default false).
- The interface is `${bus}${slot}`; rootfs is slot 0. Same defaults as today give the same JSON:
  `tests/golden/vm.json` must not change.
- `iothread` only for scsi and virtio; `discard = "on"` stays for all. Set the provider's boot
  order to the root disk when its bus is not scsi (check what the provider needs; the e2e decides).
- Checks (exact messages, each with a bad fixture): two disks on one interface; slot over the bus
  limit (sata 0-5, virtio 0-15, scsi 0-30); `format` on storage that is not file based (zfspool,
  lvm, lvmthin); `serial` longer than 20 or not `[A-Za-z0-9_-]`; `ssd` with bus virtio; any of
  these options on a container ("only for VMs").
- A bus change on an existing disk is a different interface: `droppedDisks` already refuses it.
  Say so in the docs; no new guard.
- Not in scope: speed limits, aio, replicate per disk, a quarry move for bus changes.

## e2e
New `tests/e2e/disks.sh` (+ data file), VMID 211, MAC 02:00:00:00:02:11, IP 10.99.0.41/24, gw
10.99.0.1, bridge vmbr1, node quarry-pve-1, storage local. The VM: root on virtio (format raw), a data
disk on virtio slot 1 with serial `data`, format qcow2. Its NixOS config (a new e2e image output in
`flake.nix`, like `e2e-vm-image`, plus a guest file in `tests/e2e/`) mounts
`/dev/disk/by-id/virtio-data` as xfs with `autoFormat`. Check: `qm config` has virtio0/virtio1 with
serial and format; the guest booted (agent answers); `findmnt /srv/data` is xfs; root is `/dev/vda*`;
a second plan has no change; retire and gone. Add it to the Makefile `e2e` target.

## Done when
Fast tests and lint pass; `vm.json` unchanged; e2e disks passes once; branch `vm-disk-options`
pushed; report written.
## Testbed rules (all workers)
- You run on dev-02. The testbed API is `https://10.77.0.31:8006/`; the token is in
  `~/.config/quarry/testbed/token` (never print it, never commit it). Copy the env setup from
  `tests/e2e/fw.sh`.
- Other workers use the testbed at the same time. Run every e2e script and every command that
  changes the testbed under the lock: `flock ~/.cache/quarry-testbed.lock tests/e2e/<x>.sh`.
- Use only your own VMIDs, MACs and addresses (below). Never touch another guest, storage or job.
- An e2e script cleans what an earlier failed run of itself left (copy the pre-clean block of
  `tests/e2e/fw.sh`), and removes its guests at the end (retire them, as `vm.sh` does).
- Guests reach the outside only through the node: `ssh -J quarry@10.77.0.31 root@<ip>`. A NixOS
  26.11 guest may refuse dev-02's ssh (known bug quarry-2se.12): check NixOS guests through the
  guest agent (`ssh quarry@10.77.0.31 sudo qm guest exec <vmid> -- /run/current-system/sw/bin/<cmd>`).
- A long command: run it in the background and wait; never sleep-poll more than the test needs.

## Repo rules
- Read `AGENTS.md`, `docs/design.md`, `docs/known-issues.md` first. Load the `code-style` skill.
- Red-green TDD: a fixture or Go test that fails first, then the code. Put red and green in the report.
- Fast tests: `nix develop -c bash tests/run.sh` and `nix develop -c go test ./...`. Goldens:
  `UPDATE=1 nix develop -c bash tests/run.sh`, then check with `git diff tests/golden` that only the
  goldens you meant changed. Every golden must pass `tofu validate` (run.sh does it in nix develop).
- Commits: `type(scope): subject`, lowercase, no AI trailers. Commit and `git push -u origin <branch>`
  at each green step. Never merge, never push main, never rebase others' branches.
- Docs as you go: a rule in `docs/design.md`, a gotcha in `docs/known-issues.md`, one dated line in
  `docs/progress.md`, and a plain-language guide in `docs/guides/<topic>.md` (it becomes a chapter of
  the docs site later: write it for a person who knows Proxmox and a little Nix).
- A check that fails twice for the same reason: stop and report what you tried.
- At the end: `make lint`, the fast tests, and your e2e once. Report: what changed, red and green,
  e2e output lines, open questions. Write the report to `~/reports/<name>.md` and end your turn.
