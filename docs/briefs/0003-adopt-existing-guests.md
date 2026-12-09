# Brief 0003: adopt an existing guest

## Goal
quarry takes over a guest that already runs on the cluster (made by nixmox, by hand, or by
another tool) without touching it: the first `quarry plan` after adoption shows **no change** to
the guest, and later changes to the data apply as for any quarry guest. This is how every nixmox
guest moves to the nixos repo (nixos repo docs/plans/migration.md, section 3).

## Files to read
`lib/schema.nix` (guest options, `image`), `lib/tofu.nix` (container and VM resources, seed file
resources, `ignore_changes`), `lib/checks.nix`, `lib/default.nix` (`seedImage`),
`internal/plan/plan.go` (guards: VMID in use, refused deletes), `cmd/quarry/main.go`,
`tests/run.sh`, `tests/fixtures/`, `tests/golden/`, `tests/e2e/lxc.sh` and `vm.sh` (testbed
pattern), `docs/known-issues.md` (line on bpg adopting a VMID), `docs/design.md`.

## Design (implement this; change it only with a reason in your report)
1. Guest option `adopt = true` (default false). For an adopted guest:
   - `image` is not needed (make it optional for adopted guests; a check refuses a non-adopted
     guest without `image`), and no seed file resource is made;
   - quarry writes an OpenTofu `import` block for the guest resource (id `<node>/<vmid>`, check the
     bpg 0.123 import id format) and for each other resource that already exists (HA rule,
     replication job, firewall options) only if bpg supports import for it; else document it;
   - creation-only attributes (template file, `import_from`, initialization user and password,
     `started` at create) are in `ignore_changes` so that the import plans as a no-op.
2. The VMID guard in `plan.go`: an adopted guest's VMID is expected to be in use; refuse when it is
   **not** in use (the data names a guest that does not exist), and refuse when the live guest's
   node or kind differs from the data.
3. A plan that imports must change nothing on the imported guest: the guard refuses an import that
   also updates or replaces the guest, and prints the attribute diff so the data can be fixed.
   (Import plus update in one apply is how data mistakes reach a live guest.)
4. After a successful apply, `adopt = true` may stay: once the guest is in state, the import block
   is a no-op. Say in the docs whether it should be removed.
5. Pool membership: if the guest data names a pool and the live guest is not in it, that is a
   change and is refused by point 3; document the root step (`pvesh set /pools/<pool> --vms <id>`)
   that comes before adoption.

## Tests
- Fixtures and goldens: `good/adopt-lxc.nix`, `good/adopt-vm.nix` (golden JSON has the import
  blocks, no seed resources); `bad/adopt-no-image.nix` (non-adopted guest without image),
  red first.
- e2e `tests/e2e/adopt.sh` on the testbed (copy lxc.sh/vm.sh patterns, credentials in
  `~/.config/quarry/testbed/`): make an LXC (VMID 231) and a VM (VMID 232) with `pct`/`qm` over the
  testbed API or SSH, **not** with quarry; adopt both with matching data; `quarry plan` must show
  imports and zero changes; `quarry apply`; plan again: "No changes"; change the memory in the data:
  plan shows one in-place update; apply; check the live value; then a wrong-node data entry must be
  refused. Clean up the two guests at the end.
- Use free MACs and IPs in 10.99.0.0/24 that no other e2e uses (grep tests/e2e first).

## Constraints
- Copy the repo's patterns: checks in `lib/checks.nix` with fixtures, guards in `internal/plan`,
  goldens for generated JSON. No new dependency. Red-green TDD; put red and green in the report.
- Never touch the lab cluster (nexus, vector, yoda); the testbed only.
- ASD-STE100 for docs. Update `docs/reference/` pages (options are generated) and add a guide
  `docs/guides/adopt-a-guest.md` (sidebar in `site/astro.config.mjs`).
- Commit on branch `adopt` in small steps; push at each green step. Do not merge.

## Done when
`make check` passes on dev-02, and `tests/e2e/adopt.sh` passes on the testbed. Report: what
changed, red/green results, the e2e output tail, open points, to `~/reports/build-adopt.md`.

## Amendment
Adoption is driven by the live config, not by hand-written data. Add a command
`quarry adopt NODE/VMID [NAME]` (read-only API calls) that reads the live guest (lxc or qemu
config, network, disks, storage, pool, HA, options) and prints the guest's data in quarry's schema
as a Nix file with `adopt = true`, so that the data matches the live guest by construction.
Everything quarry cannot express goes into a comment block at the top of that file that lists the
unmatched keys, and the command exits 3 when there are any. The import plan of a generated file
must show zero changes: make that the core e2e assertion in `tests/e2e/adopt.sh` (generate with
`quarry adopt`, then plan: no change; then apply; plan again: "No changes"). The rest of the brief
(import blocks, no seed, guards, refusal of import plus update) stays.
