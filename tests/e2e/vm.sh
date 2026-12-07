#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): create a NixOS
# VM, check it runs, check a second plan is empty, check the destroy guard, destroy it.
set -euo pipefail
cd "$(dirname "$0")/../.."

token=$(sed 's/^PVEAPIToken=//' "${QUARRY_TESTBED_TOKEN:-$HOME/.config/quarry/testbed/token}")
export PROXMOX_VE_ENDPOINT=https://10.77.0.31:8006/ PROXMOX_VE_API_TOKEN=$token PROXMOX_VE_INSECURE=true
mkdir -p "$HOME/.cache"
QUARRY_DIR=$(mktemp -d "$HOME/.cache/quarry-e2e.XXXXXX")
export QUARRY_DIR
echo "work folder: $QUARRY_DIR"

quarry=$(nix build --no-link --print-out-paths .#quarry)/bin/quarry
image=$(echo "$(nix build --no-link --print-out-paths .#e2e-vm-image)"/*.qcow2)

# plan ARGS: the extra fleet.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/fleet.nix { kind = \"vm\"; image = \"$image\"; $1 }) ];
    }"
}
expect() {
  local want=$1 got=0
  shift
  "$@" || got=$?
  [[ $got == "$want" ]] || { echo "FAIL: '$*' exited $got, want $want"; exit 1; }
}
status() {
  curl -fsSk -H "Authorization: PVEAPIToken=$token" \
    "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-1/qemu/202/status/current" | jq -r .data.status
}

# A failed earlier run can leave VM 202 behind; the testbed's VMID 202 belongs to this test.
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
if status >/dev/null 2>&1; then
  echo "removing VM 202 left by an earlier run"
  api -X POST "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-1/qemu/202/status/stop" >/dev/null || true
  sleep 10
  api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-1/qemu/202?purge=1" >/dev/null
  sleep 10
fi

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
[[ $(status) == running ]] || { echo "FAIL: VM 202 is not running"; exit 1; }
echo "== 2b. quarry made the storage e2e-vm and the data disk is on it"
api "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-vm" | jq -e '.data.type == "zfspool"' >/dev/null ||
  { echo "FAIL: storage e2e-vm is missing"; exit 1; }
api "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-1/storage/e2e-vm/content" |
  jq -e '[.data[].volid] | any(startswith("e2e-vm:") and contains("-202-"))' >/dev/null ||
  { echo "FAIL: no disk of 202 on e2e-vm"; exit 1; }
echo "== 3. a second plan has no change"
expect 0 plan ""
echo "== 4. removing it without quarry.retired is refused"
expect 1 plan "guest = false;"
echo "== 5. retired and removed: destroyed"
expect 2 plan "guest = false; retired = [ \"e2e-vm-01\" ];"
"$quarry" apply
if status >/dev/null 2>&1; then echo "FAIL: VM 202 still exists"; exit 1; fi
if api "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-vm" >/dev/null 2>&1; then
  echo "FAIL: storage e2e-vm still exists"; exit 1
fi
rm -rf "$QUARRY_DIR"
echo "e2e vm: ok"
