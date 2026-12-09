# Brief 0006: guest startup order (`startup`)

## Goal
quarry can express a guest's boot order, so guests that use it (nixmox sets it on 4 guests on
nexus, e.g. web-01 `startup: order=30,up=10,down=15`, edge-01) can be adopted without a change.

## Files to read
- lib/ (guest options, tofu.nix), internal/plan/adopt.go (how adopt maps live keys and lists
  unmatched ones), tests/golden/, tests/e2e/adopt.sh, docs/guides/ and docs/reference/.
- bpg/proxmox v0.123.1 in the nixpkgs source: the `startup` block of the container and VM resources
  (order, up_delay, down_delay) and how Read fills it when unset.

## Do
1. Option `startup = { order; up ? null; down ? null; }` (null by default: no block, as today)
   for both kinds. Map it to bpg's `startup` block in tofu.nix.
2. `quarry adopt` writes `startup` from the live `startup` key instead of listing it as unmatched.
   Handle a partial value (`order=0`, `order=1,up=0`).
3. Unset stays unset: the golden outputs of existing tests must not change.
4. Docs: the option in the reference and one line in the adopt guide.

## Constraints
- Red-green: a golden test (tests/golden) for a guest with startup, and an adopt unit test with
  live `startup: order=30,up=10,down=15` and with `order=0`. Both fail first.
- e2e: give one of the adopt e2e guests a startup value; tests/e2e/adopt.sh must still give
  "2 to import, 0 to change" and the next plan "No changes".
- Copy the patterns of the other options (e.g. how startOnBoot maps). No new dependency.

## Done when
`make check` passes, tests/e2e/adopt.sh passes on the testbed. Branch `startup` pushed.
Report ~/reports/build-startup.md with red and green.
