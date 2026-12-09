# 0006: `origin` replaces `adopt`; options to adopt VMs made without cloud-init

Date: 2026-12-09. Status: accepted.

## Context
The 5 nixmox VMs (edge-01, build-01, ci-fast-01, ci-big-01, ci-big-02) cannot be adopted with the
schema of quarry 0.2: `quarry adopt` lists keys that quarry has no option for, and the import plan
would change them (a cloud-init drive added, balloon=0, iothread=1, vga std). These VMs set their
own name and addresses; they have no cloud-init drive and no `ipconfig`.

`adopt = true` says how quarry treats a guest. A second state for "made by quarry" is the default.
One field with named values reads better and leaves room for a third origin without a second bool.

## Decision
Schema (lib/schema.nix), all defaults give the same OpenTofu JSON as before:

- `origin = "quarry" | "adopted"` (default `"quarry"`). `adopt` stays for one release as
  `nullOr bool`: it sets `origin` (mkDefault) and prints a deprecation warning. Remove it after
  that release.
- `cloudInit` (bool, default true, VM only). false: no `initialization` block, so no drive and no
  `ipconfig`. A NIC's `ip` is now `nullOr`: required for a container and a cloud-init VM, refused
  (with `gateway` and `sshKeys`) for a VM without cloud-init.
- `balloonMiB` (nullOr unsigned, default 0, VM only). 0: no `floating` (bpg's default, balloon=0).
  N: `memory.floating = N`. null: `memory[0].floating` in `ignore_changes`, and the plan guard
  (`unreadKeys`) does not compare the balloon.
- Disk `iothread` (bool, default true). false: no `iothread` on that disk. sata never gets one.
- `vga` (nullOr enum of bpg's types, default null, VM only): `vga.type`.
- EFI `pre-enrolled-keys=0`: no option. bpg writes 0 and reads an unset one as 0, so `quarry adopt`
  accepts 0 and lists 1 as unmatched.

`quarry adopt` writes `origin = "adopted"` and these options from the live keys.

Rejected:
- `cloudInit = null` (a nullable submodule for the cloud-init settings): moves `sshKeys`,
  `cloudInitUser` and the NIC addresses, a larger schema change for no current need.
- `balloon` as a bool (true: floating = memory): the import of an unset balloon then plans an
  update (bpg reads unset as 0), and the import guard refuses it.
- A `preEnrolledKeys` option: no guest needs 1.

## Consequences
The 5 VMs adopt with only `description` and `netN.firewall` unmatched; the orchestrator clears
those in Proxmox before the import. A memory change of a VM with `balloonMiB = null` writes
balloon=0 (provider limit, docs/known-issues.md). The consumer (0mega24/nixos) changes
`adopt = true` to `origin = "adopted"` in its proxmox.nix files in the same tandem space; its lock
moves to the quarry release with `origin` before that change merges.
