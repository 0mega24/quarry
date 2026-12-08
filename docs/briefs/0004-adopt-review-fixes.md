# Brief 0004: review fixes for adopt (branch adopt)

A read-only review of branch `adopt` found the problems below. Fix them in this order. Critical and
high: one commit each, each with its own red test and check. Medium and low: one batch. Keep the
design of brief 0003; change it only with a reason in the report.

## CRITICAL 1: the first apply after an import restarts a running guest
`internal/plan/guard.go` (importDefaults, about lines 231-273) accepts an update where the console,
cpu or memory block (container) or the agent, cpu or memory block (VM) goes from "left out" to bpg's
defaults. In bpg v0.123.1 each of these sets rebootRequired: container.go about 3803-3825 (console),
3830 (cpu), 4074-4092 (memory), then RebootContainer about 4460; vm.go about 6500-6595 (cpu),
6869-6938 (memory), then vmPowerOffForPendingChanges about 7170. `reboot_after_update` defaults to
true and lib/tofu.nix does not set it. `docs/guides/adopt-a-guest.md` says adoption does not touch
the guest: false today.
- Red first: in tests/e2e/adopt.sh record each guest's uptime (status/current `uptime`) before the
  import apply and assert after the apply that it did not restart (uptime not lower, same pid if
  you can read it). Run it on the testbed: it must fail now.
- Fix so that no adopted guest restarts, LXC and VM. Preferred: no update at all. For example,
  after the import, quarry writes the known defaults into the imported state objects (tofu state
  pull, edit only the exact keys of importDefaults, tofu state push) so the next plan is "No
  changes". Or another way that you show to be safe. For VMs also set `reboot_after_update = false`
  if that is needed. A guard that refuses is acceptable only as a last resort.
- Green: the e2e uptime assertion passes on the testbed; the plan after adoption is "No changes".

## HIGH 2: real changes hide in importDefaults
For hand-written or edited data, the guard passes: container cores (live unset = all cores vs data
cores = 1), VM cpu (live unset = kvm64 vs data null, apply writes qemu64), VM balloon (live unset vs
0), and possibly container swap (live unset = 512 vs data 0; check how bpg reads it).
- Fix: before the plan, for each adopted guest not yet in state, read the live config through the
  API and compare these keys with the data; refuse a difference and print it. Red tests in
  internal/plan for each key.

## MEDIUM and LOW (one batch)
3. adopt.go about 363: a container mount point without a `backup` key is not backed up by Proxmox;
   write `backup = false` unless the live value is 1.
4. lib/tofu.nix createdOnly (about 66): `initialization[0].user_account` is ignored forever while
   adopt = true. Either stop ignoring it once the guest is in state, or report it clearly in the
   plan and the guide (later sshKeys or cloudInitUser changes never reach an adopted guest).
5. Document in the guide that a VM with SeaBIOS/i440fx, no cloud-init drive or no EFI disk cannot be
   adopted yet, and what to do.
6. guard.go about 205-223: importsWithChanges must require actions == [update] for the noise case;
   an import with replace must be refused even when the guest is in quarry.retired.
7. adopt.go about 491: report the VM `boot` key in the unmatched list when it is dropped.
8. List guest-level firewall ipsets and aliases as unmatched (adopt.go about 78-83).

## Done when
`make check` on dev-02 passes, `tests/e2e/adopt.sh` passes on the testbed with the uptime
assertions, and `docs/guides/adopt-a-guest.md` is true. Report the red and green of each item in
~/reports/fix-adopt.md, then stop. Commit on branch `adopt`, push at each green step. Do not merge.
