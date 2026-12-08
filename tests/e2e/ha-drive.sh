#!/usr/bin/env bash
# Runs the HA end-to-end test from the laptop: tests/e2e/ha.sh runs on dev-02 in its three phases,
# and quarry-pve-2 is hard-stopped and started on vector between them (only the laptop has root
# SSH to vector). dev-02's clone must be on the commit under test.
set -euo pipefail
cd "$(dirname "$0")/../.."
source testbed/testbed.env

# phase NAME: run that phase on dev-02 (longer than hc exec allows), show its log, pass its exit.
phase() {
  local t=e2e-ha-$1 r
  hc run --bg --rm --on dev-02 --name "$t" --cwd projects/quarry -- \
    bash -c "set -o pipefail; tests/e2e/ha.sh $1 2>&1 | tee ~/reports/$t.log" >/dev/null
  until r=$(hc wait "dev-02/$t") && jq -e .ended <<<"$r" >/dev/null; do :; done
  hc exec --on dev-02 -- cat "reports/$t.log"
  return "$(jq -r .exit_code <<<"$r")"
}
power() { ssh -o BatchMode=yes "$VECTOR" "qm $1 ${IDS[1]}"; }
# Never leave the node off, whatever fails.
trap 'power start >/dev/null 2>&1 || true' EXIT

phase up
echo "== quarry-pve-2: hard stop"
power stop
phase failover
echo "== quarry-pve-2: start"
power start
phase back
