#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): a Debian cloud image VM
# (no guest agent, cloud-init user debian) that dev-02's key logs in to, and a NixOS VM with the host
# CPU type that can run KVM itself. A second plan is empty; both are retired.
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
image=$(echo "$(nix build --no-link --print-out-paths .#e2e-vm-image)"/*.qcow2)
key=$(cat "$HOME/.ssh/id_ed25519.pub")

# plan ARGS: the extra foreign.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      inherit pkgs;
      modules = [ (import ./tests/e2e/foreign.nix { inherit pkgs; image = \"$image\"; sshKey = \"$key\"; $1 }) ];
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
node1() { ssh -o BatchMode=yes -o ConnectTimeout=5 quarry@10.77.0.31 "$@"; }
# debian CMD: run CMD in the Debian guest through the node; its host key goes to a throwaway file.
known=$QUARRY_DIR/known_hosts
debian() {
  ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new \
    -o UserKnownHostsFile="$known" -J quarry@10.77.0.31 debian@10.99.0.61 "$@"
}
# agent_exec CMD...: run a command in VM 232 through the guest agent; prints its output.
agent_exec() {
  node1 "sudo qm guest exec 232 -- $*" | jq -er 'select(.exitcode == 0) | ."out-data" // ""'
}

# A failed earlier run can leave VMs 231 and 232 behind; the testbed's VMIDs 231-232 belong to this test.
for id in 231 232; do
  if api "$E/nodes/quarry-pve-1/qemu/$id/status/current" >/dev/null 2>&1; then
    echo "removing VM $id left by an earlier run"
    api -X POST "$E/nodes/quarry-pve-1/qemu/$id/status/stop" >/dev/null || true
    sleep 10
    api -X DELETE "$E/nodes/quarry-pve-1/qemu/$id?purge=1" >/dev/null
    sleep 5
  fi
done
# ... and seed files an upload left without state (a dropped connection after the upload ended).
api "$E/nodes/quarry-pve-1/storage/local/content?content=import" |
  jq -r '.data[].volid | select(test("^local:import/quarry-e2e-(debian|nested)-01-")) | @uri' |
  while read -r volid; do
    echo "removing seed file $volid left by an earlier run"
    api -X DELETE "$E/nodes/quarry-pve-1/storage/local/content/$volid" >/dev/null
  done

echo "== 1. create"
expect 2 plan ""
"$quarry" apply
api "$E/nodes/quarry-pve-1/qemu/232/config" | jq -e '.data.cpu | startswith("host")' >/dev/null ||
  { echo "FAIL: VM 232 has no host CPU type"; exit 1; }
echo "== 2. dev-02's key logs in to the Debian guest as debian"
for _ in $(seq 60); do debian true 2>/dev/null && break; sleep 3; done
[[ $(debian hostname) == e2e-debian-01 ]] || { echo "FAIL: hostname is not e2e-debian-01"; exit 1; }
debian ip -4 addr | grep -q "inet 10.99.0.61/24" || { echo "FAIL: no 10.99.0.61/24"; exit 1; }
echo "== 3. the NixOS guest can run KVM itself"
# The testbed nodes are VMs on vector: the guest gets vmx only when vector offers nested KVM.
if [[ $(node1 'grep -c -E "vmx|svm" /proc/cpuinfo || true') == 0 ]] ||
  ! node1 'grep -qx -E "Y|1" /sys/module/kvm_intel/parameters/nested /sys/module/kvm_amd/parameters/nested 2>/dev/null'; then
  echo "SKIP nested: quarry-pve-1 has no vmx/svm or nested KVM is off on it"
else
  for _ in $(seq 60); do node1 'sudo qm guest cmd 232 ping' >/dev/null 2>&1 && break; sleep 3; done
  agent_exec /run/current-system/sw/bin/test -c /dev/kvm >/dev/null || { echo "FAIL: no /dev/kvm in VM 232"; exit 1; }
  [[ $(agent_exec /run/current-system/sw/bin/grep -c -e vmx -e svm /proc/cpuinfo) -gt 0 ]] ||
    { echo "FAIL: no vmx or svm in VM 232"; exit 1; }
fi
echo "== 4. a second plan has no change"
expect 0 plan ""
echo "== 5. retired and removed: destroyed"
expect 2 plan "guest = false; retired = [ \"e2e-debian-01\" \"e2e-nested-01\" ];"
"$quarry" apply
for id in 231 232; do
  if api "$E/nodes/quarry-pve-1/qemu/$id/status/current" >/dev/null 2>&1; then echo "FAIL: VM $id still exists"; exit 1; fi
done
rm -rf "$QUARRY_DIR"
echo "e2e foreign: ok"
