#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): create a NixOS
# container, check it runs, check a second plan is empty, migrate it and move its volume, check the destroy guard, destroy it.
set -euo pipefail
cd "$(dirname "$0")/../.."

token=$(sed 's/^PVEAPIToken=//' "${QUARRY_TESTBED_TOKEN:-$HOME/.config/quarry/testbed/token}")
export PROXMOX_VE_ENDPOINT=https://10.77.0.31:8006/ PROXMOX_VE_API_TOKEN=$token PROXMOX_VE_INSECURE=true
mkdir -p "$HOME/.cache"
QUARRY_DIR=$(mktemp -d "$HOME/.cache/quarry-e2e.XXXXXX")
export QUARRY_DIR
echo "work folder: $QUARRY_DIR"

quarry=$(nix build --no-link --print-out-paths .#quarry)/bin/quarry
image=$(echo "$(nix build --no-link --print-out-paths .#e2e-lxc-image)"/tarball/*.tar.xz)

# plan ARGS: the extra fleet.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/fleet.nix { image = \"$image\"; $1 }) ];
    }"
}
expect() {
  local want=$1 got=0
  shift
  "$@" || got=$?
  [[ $got == "$want" ]] || { echo "FAIL: '$*' exited $got, want $want"; exit 1; }
}
# guest FIELD: a field of container 201 from the cluster list, on whatever node it is; fails if it is gone.
guest() {
  curl -fsSk -H "Authorization: PVEAPIToken=$token" "${PROXMOX_VE_ENDPOINT}api2/json/cluster/resources?type=vm" |
    jq -er ".data[] | select(.vmid == 201) | .$1"
}
status() { guest status; }
# running_on NODE: wait up to a minute until the guest runs on NODE (the cluster list lags a little).
running_on() {
  for _ in $(seq 30); do
    [[ $(guest node) == "$1" && $(status) == running ]] && return
    sleep 2
  done
  return 1
}

# A failed earlier run can leave container 201 behind; the testbed's VMID 201 belongs to this test.
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
if status >/dev/null 2>&1; then
  echo "removing container 201 left by an earlier run"
  api -X POST "${PROXMOX_VE_ENDPOINT}api2/json/nodes/$(guest node)/lxc/201/status/stop" >/dev/null || true
  node=$(guest node)
  sleep 10
  api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/nodes/$node/lxc/201?purge=1" >/dev/null
  sleep 10
fi
# ... and its storage, which a new run creates again.
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-lxc" >/dev/null 2>&1 || true
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/cluster/backup/e2e-lxc" >/dev/null 2>&1 || true

echo "== 1. create"
expect 2 plan ""
"$quarry" apply
echo "== 1b. a plan with no state may not take over the guest by its VMID"
(
  QUARRY_DIR=$(mktemp -d "$HOME/.cache/quarry-e2e.XXXXXX")
  export QUARRY_DIR
  expect 1 plan ""
  rm -rf "$QUARRY_DIR"
) || exit 1
echo "== 2. it runs"
running_on quarry-pve-1 || { echo "FAIL: container 201 is not running"; exit 1; }
echo "== 2b. quarry made the storage e2e-lxc and the data disk is on it"
api "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-lxc" | jq -e '.data.type == "zfspool"' >/dev/null ||
  { echo "FAIL: storage e2e-lxc is missing"; exit 1; }
api "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-1/storage/e2e-lxc/content" |
  jq -e '[.data[].volid] | any(startswith("e2e-lxc:") and contains("-201-"))' >/dev/null ||
  { echo "FAIL: no disk of 201 on e2e-lxc"; exit 1; }
echo "== 2c. the backup job e2e-lxc backs up 201"
api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/backup/e2e-lxc" |
  jq -e '.data.vmid == "201" and .data.storage == "local" and .data["prune-backups"]["keep-last"] == "2"' >/dev/null ||
  { echo "FAIL: backup job e2e-lxc is missing or wrong"; exit 1; }
echo "== 3. a second plan has no change"
expect 0 plan ""
echo "== 4. a new node migrates the container"
expect 2 plan "node = \"quarry-pve-2\";"
"$quarry" apply
running_on quarry-pve-2 || { echo "FAIL: container 201 is not running on quarry-pve-2"; exit 1; }
expect 0 plan "node = \"quarry-pve-2\";"
echo "== 4b. a new storage for the data volume: plan stops, quarry move moves it"
expect 1 plan "node = \"quarry-pve-2\"; dataStorage = \"local\";"
[[ -f $QUARRY_DIR/moves.json ]] || { echo "FAIL: plan saved no moves"; exit 1; }
"$quarry" move
api "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-2/lxc/201/config" | jq -e '.data.mp0 | startswith("local:")' >/dev/null ||
  { echo "FAIL: mp0 of 201 is not on local"; exit 1; }
running_on quarry-pve-2 || { echo "FAIL: container 201 is not running again"; exit 1; }
expect 0 plan "node = \"quarry-pve-2\"; dataStorage = \"local\";"
echo "== 5. removing it without quarry.retired is refused"
expect 1 plan "guest = false;"
echo "== 6. retired and removed: destroyed"
expect 2 plan "guest = false; retired = [ \"e2e-lxc-01\" ];"
"$quarry" apply
if status >/dev/null 2>&1; then echo "FAIL: container 201 still exists"; exit 1; fi
if api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/backup/e2e-lxc" >/dev/null 2>&1; then
  echo "FAIL: backup job e2e-lxc still exists"; exit 1
fi
if api "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-lxc" >/dev/null 2>&1; then
  echo "FAIL: storage e2e-lxc still exists"; exit 1
fi
rm -rf "$QUARRY_DIR"
echo "e2e lxc: ok"
