#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): the cluster firewall on,
# a container whose firewall drops ping from its node, then a rule that lets it in, then all of it
# removed and the cluster firewall off again. A node rule drops ping to quarry-pve-1 on the way.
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
image=$(echo "$(nix build --no-link --print-out-paths .#e2e-lxc-image)"/tarball/*.tar.xz)

# plan ARGS: the extra fw.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/fw.nix { image = \"$image\"; $1 }) ];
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
# pings: the node's ping to the container (its vmbr1 address is the alias e2egw).
pings() { node1 'ping -c2 -W2 10.99.0.26' >/dev/null 2>&1; }

# A failed earlier run can leave its container and firewall objects behind.
if api "$E/nodes/quarry-pve-1/lxc/206/status/current" >/dev/null 2>&1; then
  echo "removing container 206 left by an earlier run"
  api -X POST "$E/nodes/quarry-pve-1/lxc/206/status/stop" >/dev/null || true
  sleep 10
  api -X DELETE "$E/nodes/quarry-pve-1/lxc/206?purge=1" >/dev/null
  sleep 5
fi
api -X DELETE "$E/cluster/firewall/groups/e2essh" >/dev/null 2>&1 || true
api -X DELETE "$E/cluster/firewall/ipset/e2eadm/10.77.0.0%2F24" >/dev/null 2>&1 || true
api -X DELETE "$E/cluster/firewall/ipset/e2eadm" >/dev/null 2>&1 || true
api -X DELETE "$E/cluster/firewall/aliases/e2egw" >/dev/null 2>&1 || true

echo "== 1. cluster firewall on; the container's firewall drops ping"
expect 2 plan ""
"$quarry" apply
api "$E/cluster/firewall/options" | jq -e '.data.enable == 1' >/dev/null || { echo "FAIL: cluster firewall is off"; exit 1; }
api "$E/nodes/quarry-pve-1/lxc/206/firewall/options" | jq -e '.data.enable == 1 and .data.policy_in == "DROP"' >/dev/null ||
  { echo "FAIL: container firewall options"; exit 1; }
api "$E/nodes/quarry-pve-1/lxc/206/config" | jq -e '.data.net0 | contains("firewall=1")' >/dev/null ||
  { echo "FAIL: net0 has no firewall flag"; exit 1; }
sleep 15
if pings; then echo "FAIL: ping got through the DROP policy"; exit 1; fi
echo "== 2. a rule for ICMP from the alias lets ping in"
expect 2 plan "allowPing = true;"
"$quarry" apply
for _ in $(seq 15); do pings && break; sleep 2; done
pings || { echo "FAIL: ping is still dropped"; exit 1; }
echo "== 3. a second plan has no change"
expect 0 plan "allowPing = true;"
echo "== 3b. a node rule drops ping to quarry-pve-1"
expect 2 plan "allowPing = true; nodeRule = true;"
"$quarry" apply
api "$E/nodes/quarry-pve-1/firewall/rules" | jq -e 'any(.data[]; .action == "DROP" and .proto == "icmp")' >/dev/null ||
  { echo "FAIL: no node rule"; exit 1; }
sleep 15
if ping -c2 -W2 10.77.0.31 >/dev/null 2>&1; then echo "FAIL: ping to the node got through its DROP rule"; exit 1; fi
expect 0 plan "allowPing = true; nodeRule = true;"
echo "== 3c. the node rule removed: ping to the node works again"
expect 2 plan "allowPing = true;"
"$quarry" apply
for _ in $(seq 15); do ping -c1 -W2 10.77.0.31 >/dev/null 2>&1 && break; sleep 2; done
ping -c2 -W2 10.77.0.31 >/dev/null || { echo "FAIL: ping to the node is still dropped"; exit 1; }
api "$E/nodes/quarry-pve-1/firewall/rules" | jq -e '.data == []' >/dev/null || { echo "FAIL: node rules left"; exit 1; }
echo "== 4. retired: the container and the firewall objects go, the cluster firewall is turned off"
expect 2 plan "guest = false; enable = false; retired = [ \"e2e-fw-01\" ];"
"$quarry" apply
api "$E/cluster/firewall/options" | jq -e '(.data.enable // 0) == 0' >/dev/null || { echo "FAIL: cluster firewall is still on"; exit 1; }
if api "$E/cluster/firewall/groups/e2essh" >/dev/null 2>&1; then echo "FAIL: group e2essh still exists"; exit 1; fi
rm -rf "$QUARRY_DIR"
echo "e2e fw: ok"
