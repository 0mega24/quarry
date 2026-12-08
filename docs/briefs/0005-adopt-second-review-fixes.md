# Brief 0005: adopt, second review fixes (state fill)

## Goal
Fix the findings of the second review of the adopt branch, so that no path restarts a live guest
and the state fill cannot lose or overwrite state.

## Findings (from the review, file:line at 6a82c17)
1. HIGH. internal/plan/plan.go:62 (dropPlan) with :112 and :467. If fillState fails or never runs
   after an import apply (Ctrl-C, crash, lock or disk error), fill.json stays; the next `quarry plan`
   deletes it at line 62. The guest is then in the state, checkAdoptions skips it, and the plan shows
   a plain update of the noise keys, which passes every guard: `quarry apply` restarts the guest.
   Fix: at the start of Plan, when fill.json exists, run fillState and stop on error; take fillFile
   out of dropPlan. Also a permanent guard: refuse an update of a guest with `adopt = true` when all
   changed keys are importNoise keys (covers a lost fill.json).
2. MEDIUM. plan.go:194-207: pull, modify, push without a lock between the steps. Fix: flock on the
   work folder for Plan and Apply; skip the push when fillAttributes changed nothing.
3. MEDIUM. guard.go:249-256 and :325: the fill writes plan 1's `after`, checking "known" only at the
   top level. A nested unknown attribute would be left out and could break state decode. Fix: skip
   blocks named in after_unknown; after the push, run `tofu show -json` and push the pulled state
   back if it fails.
6. LOW. guard.go:463-489 unreadKeys: add `cpuunits` and VM `onboot` if bpg reads them as defaults
   when unset (check bpg's source in the Go module cache or vendor; say what you found).

## Constraints
- Red-green for each finding: a unit test that fails first. For finding 1 also an e2e step in
  tests/e2e/adopt.sh: make fillState fail once (or remove the fill), run `quarry plan`, and show the
  guard refuses / the fill runs first; the guest's pid and uptime stay the same.
- Finding 1 is its own commit with its own check. Findings 2, 3, 6 are one batch commit.
- Copy the patterns already in plan.go and guard.go. No new dependency.

## Done when
- `make check` passes; `tests/e2e/adopt.sh` passes on the testbed with the new step.
- Branch adopt pushed (force-with-lease only if you rebase). Report at ~/reports/fix-adopt-2.md with
  red and green for each finding.
