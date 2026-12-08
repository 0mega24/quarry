#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): a NixOS VM with its root
# and a data disk on virtio. The guest finds the data disk by its serial and mounts it; then a second
# plan is empty and the VM is retired.
set -euo pipefail
cd "$(dirname "$0")/../.."

STATE=$HOME/.config/quarry/testbed
token=$(sed 's/^PVEAPIToken=//' "${QUARRY_TESTBED_TOKEN:-$STATE/token}")
export PROXMOX_VE_ENDPOINT=https://10.77.0.31:8006/ PROXMOX_VE_API_TOKEN=$token PROXMOX_VE_INSECURE=true
mkdir -p "$HOME/.cache"
QUARRY_DIR=$(mktemp -d "$HOME/.cache/quarry-e2e.XXXXXX")
export QUARRY_DIR
echo "work folder: $QUARRY_DIR"

quarry=$(nix build --no-link --print-out-paths .#quarry)/bin/quarry
image=$(echo "$(nix build --no-link --print-out-paths .#e2e-disks-image)"/*.qcow2)

# plan ARGS: the extra disks.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/disks.nix { image = \"$image\"; $1 }) ];
    }"
}
expect() {
  local want=$1 got=0
  shift
  "$@" || got=$?
  [[ $got == "$want" ]] || { echo "FAIL: '$*' exited $got, want $want"; exit 1; }
}
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
E=${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-1/qemu
# in_guest CMD ARGS: the stdout of a command in the guest, through the guest agent (quarry-2se.12).
in_guest() {
  ssh -o BatchMode=yes -o ConnectTimeout=5 quarry@10.77.0.31 sudo qm guest exec 211 -- "/run/current-system/sw/bin/$1" "${@:2}" |
    jq -r '."out-data" // ""'
}

# A failed earlier run can leave VM 211 behind; the testbed's VMID 211 belongs to this test.
if api "$E/211/status/current" >/dev/null 2>&1; then
  echo "removing VM 211 left by an earlier run"
  api -X POST "$E/211/status/stop" >/dev/null || true
  sleep 10
  api -X DELETE "$E/211?purge=1" >/dev/null
  sleep 10
fi

echo "== 1. create"
expect 2 plan ""
"$quarry" apply
echo "== 2. both disks are on virtio, with their serial and format"
api "$E/211/config" | jq -e '
  (.data.virtio0 | test("\\.raw|format=raw")) and
  (.data.virtio1 | test("\\.qcow2|format=qcow2") and contains("serial=data")) and
  (.data.boot | contains("virtio0")) and (.data | has("scsi0") | not)' >/dev/null ||
  { echo "FAIL: disks in the config:"; api "$E/211/config" | jq '.data | {boot, virtio0, virtio1, scsi0}'; exit 1; }
echo "== 3. the guest booted (its agent answers)"
for _ in $(seq 90); do
  api -X POST "$E/211/agent/ping" >/dev/null 2>&1 && break
  sleep 2
done
api -X POST "$E/211/agent/ping" >/dev/null || { echo "FAIL: the guest agent does not answer"; exit 1; }
echo "== 4. /srv/data is the serial disk, as xfs; root is on /dev/vda"
fs=$(in_guest findmnt -no FSTYPE /srv/data)
[[ $fs == xfs* ]] || { echo "FAIL: /srv/data is '$fs', want xfs"; exit 1; }
root=$(in_guest findmnt -no SOURCE /)
[[ $root == /dev/vda* ]] || { echo "FAIL: root is on '$root', want /dev/vda*"; exit 1; }
echo "== 5. a second plan has no change"
expect 0 plan ""
echo "== 6. retired and removed: destroyed"
expect 2 plan "guest = false; retired = [ \"e2e-disks-01\" ];"
"$quarry" apply
if api "$E/211/status/current" >/dev/null 2>&1; then echo "FAIL: VM 211 still exists"; exit 1; fi
rm -rf "$QUARRY_DIR"
echo "e2e disks: ok"
