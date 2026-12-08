# Brief 0002: VM root file system type (bd quarry-2se.13.3)

## Goal
A quarry VM's root can be ext4 (today), xfs or btrfs (with subvolumes), chosen in the guest's NixOS
config, and still boots on Proxmox with UEFI, grows to `rootfs.sizeGiB`, and takes cloud-init.

## Files to read
`modules/proxmox-vm.nix` (imports nixpkgs `virtualisation/disk-image.nix`: GPT + ESP + ext4 root,
fixed), `lib/default.nix` (`seedImage` uses `config.system.build.image` and `image.filePath`),
`flake.nix` (`e2e-vm-image`), nixpkgs `nixos/modules/image/repart.nix` and
`nixos/modules/system/boot/systemd/repart.nix`, `tests/e2e/vm.sh`, `docs/design.md`.

## Steps
1. Decision record first: `spec/decisions/0005-vm-root-image.md` (copy the format of 0002), status
   proposed. Options at least: keep make-disk-image and add fsType; the repart image builder for all
   VMs; repart only for non-ext4. Say how the root grows (systemd-repart in the initrd plus growfs),
   how the qcow2 is made, what changes for existing ext4 VMs (preferred: nothing). Commit it and
   report its proposal in one line in your status; then go on with the proposal (the orchestrator
   asks the user before the merge, not before the work).
2. Module option `quarry.vm.rootFsType` = ext4|xfs|btrfs (default ext4) and, for btrfs,
   `quarry.vm.btrfsSubvolumes` (attrs: mount point -> subvolume name; default
   `{ "/" = "@"; "/nix" = "@nix"; "/home" = "@home"; }`). Mount options `compress=zstd,noatime`
   for btrfs. The default path must keep making the same kind of image as today.
3. `seedImage` keeps working for every type (adapt it if the output path differs).
4. Tests: a Nix check or fixture that each type evaluates and builds (`nix build` of the three e2e
   images); e2e below.

## e2e
New `tests/e2e/rootfs.sh`, VMIDs 221 (xfs) and 222 (btrfs), MACs 02:00:00:00:02:21 and :22, IPs
10.99.0.51/24 and .52, node quarry-pve-1, storage local, rootfs.sizeGiB 10. Check through the agent:
`findmnt -n -o FSTYPE /` is xfs / btrfs; `df` shows root grown near 10G; for btrfs,
`btrfs subvolume list /` has @, @nix, @home; cloud-init gave the address; a second plan has no
change; retire and gone. Also run `tests/e2e/vm.sh` once to show ext4 still works.

## Done when
Decision record proposed; fast tests and lint pass; e2e rootfs and vm pass once; branch
`vm-root-fs` pushed; report written. The orchestrator will have Codex review the branch.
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
