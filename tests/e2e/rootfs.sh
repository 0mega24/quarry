#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): an xfs VM (221) and a
# btrfs VM (222) boot from their seed images, grow their root to the disk, take their address from
# cloud-init; a second plan is empty; then both are retired and gone.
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
xfs=$(echo "$(nix build --no-link --print-out-paths .#e2e-vm-image-xfs)"/*.qcow2)
btrfs=$(echo "$(nix build --no-link --print-out-paths .#e2e-vm-image-btrfs)"/*.qcow2)

# plan ARGS: the extra rootfs.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/rootfs.nix { images = { xfs = \"$xfs\"; btrfs = \"$btrfs\"; }; $1 }) ];
    }"
}
expect() {
  local want=$1 got=0
  shift
  "$@" || got=$?
  [[ $got == "$want" ]] || { echo "FAIL: '$*' exited $got, want $want"; exit 1; }
}
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
E=${PROXMOX_VE_ENDPOINT}api2/json
exists() { api "$E/nodes/quarry-pve-1/qemu/$1/status/current" >/dev/null 2>&1; }
# run VMID CMD ARGS: the stdout of a command in the guest, through the QEMU guest agent.
run() {
  local vmid=$1 cmd=$2
  shift 2
  ssh -o BatchMode=yes -o ConnectTimeout=5 quarry@10.77.0.31 \
    sudo qm guest exec "$vmid" -- "/run/current-system/sw/bin/$cmd" "$@" | jq -ej '."out-data" // ""'
}
# booted VMID ADDR: wait up to 5 minutes until the agent answers and cloud-init gave the address.
booted() {
  for _ in $(seq 60); do
    run "$1" ip -4 -o addr show 2>/dev/null | grep -qF " $2 " && return
    sleep 5
  done
  return 1
}

# A failed earlier run can leave VMs 221 and 222 behind; these VMIDs belong to this test.
for vmid in 221 222; do
  if exists $vmid; then
    echo "removing VM $vmid left by an earlier run"
    api -X POST "$E/nodes/quarry-pve-1/qemu/$vmid/status/stop" >/dev/null || true
    sleep 10
    api -X DELETE "$E/nodes/quarry-pve-1/qemu/$vmid?purge=1" >/dev/null
    sleep 5
  fi
done
# ... and their seed files.
for g in e2e-xfs-01 e2e-btrfs-01; do
  api -X DELETE "$E/nodes/quarry-pve-1/storage/local/content/local:import/quarry-$g-nixos.qcow2" >/dev/null 2>&1 || true
done

echo "== 1. create"
expect 2 plan ""
"$quarry" apply
for t in "221 xfs 10.99.0.51/24" "222 btrfs 10.99.0.52/24"; do
  read -r vmid fs ip <<<"$t"
  echo "== 2. VM $vmid: $fs root, grown, address from cloud-init"
  booted "$vmid" "$ip" || { echo "FAIL: VM $vmid has no agent or no $ip"; exit 1; }
  got=$(run "$vmid" findmnt -n -o FSTYPE /)
  echo "root file system: $got"
  [[ $got == "$fs" ]] || { echo "FAIL: VM $vmid root is '$got', want $fs"; exit 1; }
  size=$(run "$vmid" df -BG --output=size / | tail -1 | tr -dc 0-9)
  echo "root size: ${size}G"
  ((size >= 9)) || { echo "FAIL: VM $vmid root is ${size}G, want near 10G"; exit 1; }
done
subvols=$(run 222 btrfs subvolume list /)
echo "$subvols"
for m in "/ @" "/nix @nix" "/home @home"; do
  read -r path sub <<<"$m"
  src=$(run 222 findmnt -n -o SOURCE "$path")
  [[ $src == *"[/$sub]" ]] || { echo "FAIL: $path mounts $src, want subvolume $sub"; exit 1; }
done
for t in "221 10.99.0.51/24" "222 10.99.0.52/24"; do
  read -r vmid ip <<<"$t"
  echo "== 2b. VM $vmid: a switch updates systemd-boot in place, and the VM boots again"
  # The first switch of a deploy takes the bootloader update path (no NIXOS_INSTALL_BOOTLOADER).
  run "$vmid" env /run/current-system/bin/switch-to-configuration boot >/dev/null || true
  got=$(run "$vmid" bootctl is-installed 2>/dev/null || true)
  [[ $got == yes* ]] || { echo "FAIL: VM $vmid: systemd-boot is not installed after a switch ($got)"; exit 1; }
  ssh -o BatchMode=yes -o ConnectTimeout=5 quarry@10.77.0.31 sudo qm reboot "$vmid"
  booted "$vmid" "$ip" || { echo "FAIL: VM $vmid did not come back after the reboot"; exit 1; }
done
echo "== 3. a second plan has no change"
expect 0 plan ""
echo "== 4. retired and removed: destroyed"
expect 2 plan "guest = false; retired = [ \"e2e-xfs-01\" \"e2e-btrfs-01\" ];"
"$quarry" apply
for vmid in 221 222; do
  if exists $vmid; then echo "FAIL: VM $vmid still exists"; exit 1; fi
done
rm -rf "$QUARRY_DIR"
echo "e2e rootfs: ok"
