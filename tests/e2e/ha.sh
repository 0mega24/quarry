#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): a NixOS container on
# ZFS under HA, with a replica on another node. Three phases, with quarry-pve-2 powered off
# between up and failover and on between failover and back (tests/e2e/ha-drive.sh does that):
#   up        create it on quarry-pve-2, check HA, the rule and the replica
#   failover  check HA started it on quarry-pve-3
#   back      check HA moved it back, plan has no change, destroy it
set -euo pipefail
cd "$(dirname "$0")/../.."

STATE=$HOME/.config/quarry/testbed
token=$(sed 's/^PVEAPIToken=//' "${QUARRY_TESTBED_TOKEN:-$STATE/token}")
export PROXMOX_VE_ENDPOINT=https://10.77.0.31:8006/ PROXMOX_VE_API_TOKEN=$token PROXMOX_VE_INSECURE=true
mkdir -p "$HOME/.cache"
# The phases share one work folder (the OpenTofu state).
export QUARRY_DIR=$HOME/.cache/quarry-e2e-ha

quarry=$(nix build --no-link --print-out-paths .#quarry)/bin/quarry
image=$(echo "$(nix build --no-link --print-out-paths .#e2e-lxc-image)"/tarball/*.tar.xz)

# plan ARGS: the extra fleet.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/fleet.nix { test = \"ha\"; image = \"$image\"; $1 }) ];
    }"
}
expect() {
  local want=$1 got=0
  shift
  "$@" || got=$?
  [[ $got == "$want" ]] || { echo "FAIL: '$*' exited $got, want $want"; exit 1; }
}
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
# guest FIELD: a field of container 203 from the cluster list, on whatever node it is; fails if it is gone.
guest() {
  api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/resources?type=vm" |
    jq -er ".data[] | select(.vmid == 203) | .$1"
}
status() { guest status; }
# within SECONDS CMD...: run CMD every 5 seconds until it succeeds, for at most SECONDS.
within() {
  local end=$((SECONDS + $1))
  shift
  until "$@" 2>/dev/null; do
    ((SECONDS < end)) || return 1
    sleep 5
  done
}
# running_on NODE: asks NODE itself; the cluster list lags behind a move.
running_on() {
  api "${PROXMOX_VE_ENDPOINT}api2/json/nodes/$1/lxc/203/status/current" | jq -e '.data.status == "running"' >/dev/null
}
node_online() {
  api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/status" |
    jq -e ".data[] | select(.name == \"$1\") | .online == 1" >/dev/null
}
# on IP CMD: run CMD on a testbed node as quarry (sudo allowed).
on() {
  local ip=$1
  shift
  ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new \
    -o UserKnownHostsFile="$STATE/known_hosts" "quarry@$ip" "$@"
}
# volumes IP: the ZFS volumes of guest 203 on that node's pool tank.
volumes() { on "$1" "sudo zfs list -H -o name -r tank" | grep -E '/(subvol|vm)-203-' || true; }
no_replica() { [[ -z $(volumes 10.77.0.33) ]]; }
# synced: both disks have a replica on quarry-pve-3. (The job status can be left over from an
# earlier job with the same ID.)
synced() { [[ $(volumes 10.77.0.33 | wc -l) == 2 ]]; }

case ${1:-} in
up)
# An earlier run may have left a node off.
for n in quarry-pve-1 quarry-pve-2 quarry-pve-3; do
  within 900 node_online $n || { echo "FAIL: $n is offline"; exit 1; }
done
# A failed earlier run can leave container 203 behind; the testbed's VMID 203 belongs to this test.
# Purge removes it from HA and replication too.
if status >/dev/null 2>&1; then
  echo "removing container 203 left by an earlier run"
  api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/cluster/ha/resources/ct:203" >/dev/null || true
  sleep 10
  node=$(guest node)
  api -X POST "${PROXMOX_VE_ENDPOINT}api2/json/nodes/$node/lxc/203/status/stop" >/dev/null || true
  sleep 10
  api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/nodes/$node/lxc/203?purge=1" >/dev/null
  sleep 10
fi
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/cluster/ha/rules/quarry-e2e-ha-01" >/dev/null 2>&1 || true
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-ha" >/dev/null 2>&1 || true
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/cluster/backup/e2e-ha" >/dev/null 2>&1 || true
# ... and replicas, which block a new replication job.
for ip in 10.77.0.31 10.77.0.32 10.77.0.33; do
  for v in $(volumes $ip); do on $ip "sudo zfs destroy -r $v"; done
done
rm -rf "$QUARRY_DIR"
mkdir -p "$QUARRY_DIR"

echo "== 1. create"
expect 2 plan ""
"$quarry" apply
echo "== 2. it runs on quarry-pve-2 under HA, with its rule, and its replica syncs to quarry-pve-3"
within 120 running_on quarry-pve-2 || { echo "FAIL: container 203 is not running on quarry-pve-2"; exit 1; }
api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/ha/resources/ct:203" | jq -e '.data.state == "started"' >/dev/null ||
  { echo "FAIL: ct:203 is not an HA resource in state started"; exit 1; }
api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/ha/rules/quarry-e2e-ha-01" |
  jq -e '.data.type == "node-affinity" and (.data.resources | contains("ct:203"))' >/dev/null ||
  { echo "FAIL: no node-affinity rule for ct:203"; exit 1; }
api -X POST "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-2/replication/203-0/schedule_now" >/dev/null
within 300 synced || { echo "FAIL: replication 203-0 did not sync"; exit 1; }
echo "== 3. a second plan has no change"
expect 0 plan "";;
failover)
echo "== 4. quarry-pve-2 is off: HA starts the container on quarry-pve-3"
within 600 running_on quarry-pve-3 || { echo "FAIL: container 203 did not start on quarry-pve-3"; exit 1; }
;;
back)
# No plan while quarry-pve-2 is down: OpenTofu refreshes the seed file kept there, and fails.
echo "== 5. quarry-pve-2 returns: HA moves the container back (its preferred node)"
within 900 node_online quarry-pve-2 || { echo "FAIL: quarry-pve-2 did not come back"; exit 1; }
within 600 running_on quarry-pve-2 || { echo "FAIL: container 203 did not move back to quarry-pve-2"; exit 1; }
echo "== 6. the failover and the way back are no change for quarry"
expect 0 plan ""

echo "== 7. retired and removed: destroyed with its HA resource, rule and replication"
expect 2 plan "guest = false; retired = [ \"e2e-ha-01\" ];"
"$quarry" apply
if status >/dev/null 2>&1; then echo "FAIL: container 203 still exists"; exit 1; fi
if api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/ha/resources/ct:203" >/dev/null 2>&1; then
  echo "FAIL: ct:203 is still an HA resource"; exit 1
fi
within 180 no_replica || { echo "FAIL: the replica of 203 is still on quarry-pve-3: $(volumes 10.77.0.33)"; exit 1; }
rm -rf "$QUARRY_DIR"
echo "e2e ha: ok"
;;
*)
  echo "usage: $0 up|failover|back" >&2
  exit 64
  ;;
esac
