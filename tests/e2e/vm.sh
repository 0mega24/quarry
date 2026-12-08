#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): create a NixOS
# VM, check it runs, check a second plan is empty, move it, check the destroy guard, destroy it.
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
# guest FIELD: a field of VM 202 from the cluster list, on whatever node it is; fails if it is gone.
guest() {
  curl -fsSk -H "Authorization: PVEAPIToken=$token" "${PROXMOX_VE_ENDPOINT}api2/json/cluster/resources?type=vm" |
    jq -er ".data[] | select(.vmid == 202) | .$1"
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

# A failed earlier run can leave VM 202 behind; the testbed's VMID 202 belongs to this test.
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
if status >/dev/null 2>&1; then
  echo "removing VM 202 left by an earlier run"
  api -X POST "${PROXMOX_VE_ENDPOINT}api2/json/nodes/$(guest node)/qemu/202/status/stop" >/dev/null || true
  node=$(guest node)
  sleep 10
  api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/nodes/$node/qemu/202?purge=1" >/dev/null
  sleep 10
fi
# ... and its storage, which a new run creates again.
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-vm" >/dev/null 2>&1 || true
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-vm3" >/dev/null 2>&1 || true
api -X DELETE "${PROXMOX_VE_ENDPOINT}api2/json/cluster/backup/e2e-vm" >/dev/null 2>&1 || true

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
running_on quarry-pve-1 || { echo "FAIL: VM 202 is not running"; exit 1; }
echo "== 2b. quarry made the storage e2e-vm and the data disk is on it"
api "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-vm" | jq -e '.data.type == "zfspool"' >/dev/null ||
  { echo "FAIL: storage e2e-vm is missing"; exit 1; }
api "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-1/storage/e2e-vm/content" |
  jq -e '[.data[].volid] | any(startswith("e2e-vm:") and contains("-202-"))' >/dev/null ||
  { echo "FAIL: no disk of 202 on e2e-vm"; exit 1; }
echo "== 2c. the backup job e2e-vm backs up 202"
api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/backup/e2e-vm" |
  jq -e '.data.vmid == "202" and .data.storage == "local" and .data["prune-backups"]["keep-last"] == "2"' >/dev/null ||
  { echo "FAIL: backup job e2e-vm is missing or wrong"; exit 1; }
echo "== 2d. dev-02's ssh agrees on a host key with the guest (deploy-rs uses this path)"
# The fleet key has no private half here, so the login itself is refused: "Permission denied"
# proves the key exchange worked; "no matching host key type" is the bug quarry-2se.12.
out=""
for _ in $(seq 30); do
  out=$(ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -J quarry@10.77.0.31 root@10.99.0.22 true 2>&1 || true)
  grep -qE "Permission denied|no matching host key" <<<"$out" && break
  sleep 4
done
grep -q "Permission denied" <<<"$out" || { echo "FAIL: ssh to the guest: $out"; exit 1; }
echo "== 3. a second plan has no change"
expect 0 plan ""
echo "== 3b. moving the data disk to another slot is refused: it would detach the disk"
out=$(plan "dataSlot = 2;" 2>&1) && { echo "FAIL: a slot change was planned"; exit 1; }
grep -q "refusing to detach VM disks" <<<"$out" || { echo "FAIL: no detach refusal:"; tail -5 <<<"$out"; exit 1; }
echo "== 4. a new node migrates the VM with its disks"
expect 2 plan "node = \"quarry-pve-2\";"
"$quarry" apply
running_on quarry-pve-2 || { echo "FAIL: VM 202 is not running on quarry-pve-2"; exit 1; }
expect 0 plan "node = \"quarry-pve-2\";"
echo "== 4a. a new node and a storage only that node has: plan stops, quarry move migrates it"
expect 1 plan "node = \"quarry-pve-3\"; dataStorage = \"e2e-vm3\";"
"$quarry" move
running_on quarry-pve-3 || { echo "FAIL: VM 202 is not running on quarry-pve-3"; exit 1; }
api "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-3/qemu/202/config" | jq -e '.data.scsi1 | startswith("e2e-vm3:")' >/dev/null ||
  { echo "FAIL: scsi1 of 202 is not on e2e-vm3"; exit 1; }
# Left for OpenTofu: the seed file follows the guest to its node, as on any node change.
expect 2 plan "node = \"quarry-pve-3\"; dataStorage = \"e2e-vm3\";"
"$quarry" apply
expect 0 plan "node = \"quarry-pve-3\"; dataStorage = \"e2e-vm3\";"
echo "== 4b. a new data storage moves the disk"
expect 2 plan "node = \"quarry-pve-3\"; dataStorage = \"local\";"
"$quarry" apply
api "${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-3/qemu/202/config" | jq -e '.data.scsi1 | startswith("local:")' >/dev/null ||
  { echo "FAIL: scsi1 of 202 is not on local"; exit 1; }
expect 0 plan "node = \"quarry-pve-3\"; dataStorage = \"local\";"
echo "== 5. removing it without quarry.retired is refused"
expect 1 plan "guest = false;"
echo "== 6. retired and removed: destroyed"
expect 2 plan "guest = false; retired = [ \"e2e-vm-01\" ];"
"$quarry" apply
if status >/dev/null 2>&1; then echo "FAIL: VM 202 still exists"; exit 1; fi
if api "${PROXMOX_VE_ENDPOINT}api2/json/cluster/backup/e2e-vm" >/dev/null 2>&1; then
  echo "FAIL: backup job e2e-vm still exists"; exit 1
fi
if api "${PROXMOX_VE_ENDPOINT}api2/json/storage/e2e-vm" >/dev/null 2>&1; then
  echo "FAIL: storage e2e-vm still exists"; exit 1
fi
rm -rf "$QUARRY_DIR"
echo "e2e vm: ok"
