#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): a bridge and a VLAN on
# quarry-pve-3; a plan that changes them and guests together is refused; a VXLAN vnet with a
# container on quarry-pve-1 and one on quarry-pve-3 that reach each other; then all of it removed.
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

# plan ARGS: the extra net.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/net.nix { image = \"$image\"; $1 }) ];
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
on() {
  local ip=$1
  shift
  ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new \
    -o UserKnownHostsFile="$STATE/known_hosts" "quarry@$ip" "$@"
}
iface() { api "$E/nodes/quarry-pve-3/network/$1" >/dev/null 2>&1; }

# A failed earlier run can leave its guests, its SDN objects and its interfaces behind.
for id in 204 205; do
  n=$(api "$E/cluster/resources?type=vm" | jq -r ".data[] | select(.vmid == $id) | .node")
  [[ -n $n ]] || continue
  echo "removing container $id left by an earlier run"
  api -X POST "$E/nodes/$n/lxc/$id/status/stop" >/dev/null || true
  sleep 10
  api -X DELETE "$E/nodes/$n/lxc/$id?purge=1" >/dev/null
done
api -X DELETE "$E/cluster/sdn/vnets/e2enet" >/dev/null 2>&1 || true
api -X DELETE "$E/cluster/sdn/zones/e2evx" >/dev/null 2>&1 || true
api -X PUT "$E/cluster/sdn" >/dev/null 2>&1 || true
for i in vmbr9.42 vmbr9; do api -X DELETE "$E/nodes/quarry-pve-3/network/$i" >/dev/null 2>&1 || true; done
api -X PUT "$E/nodes/quarry-pve-3/network" >/dev/null 2>&1 || true
sleep 10

echo "== 1. a bridge and a VLAN on quarry-pve-3"
expect 2 plan ""
"$quarry" apply
iface vmbr9 && iface vmbr9.42 || { echo "FAIL: vmbr9 or vmbr9.42 is missing"; exit 1; }
on 10.77.0.33 'ip -br addr show vmbr9.42' | grep -q 10.42.0.13/24 || { echo "FAIL: vmbr9.42 has no address"; exit 1; }
expect 0 plan ""
echo "== 2. a node network change with guests in the same plan is refused"
expect 1 plan "nodeMtu = 1400; sdn = true;"
echo "== 3. a VXLAN vnet, and a container on it on quarry-pve-1 and on quarry-pve-3"
expect 2 plan "sdn = true;"
"$quarry" apply
api "$E/cluster/sdn/vnets/e2enet" | jq -e '.data.tag == 10043' >/dev/null || { echo "FAIL: vnet e2enet is missing"; exit 1; }
for _ in $(seq 30); do
  on 10.77.0.31 'sudo pct exec 204 -- /run/current-system/sw/bin/ping -c1 -W2 10.251.0.15' >/dev/null 2>&1 && break
  sleep 2
done
on 10.77.0.31 'sudo pct exec 204 -- /run/current-system/sw/bin/ping -c3 -W2 10.251.0.15' | grep -q ' 0% packet loss' ||
  { echo "FAIL: 204 on quarry-pve-1 does not reach 205 on quarry-pve-3"; exit 1; }
echo "== 4. a second plan has no change"
expect 0 plan "sdn = true;"
echo "== 5. retired: the guests and the SDN objects go"
expect 2 plan "retired = [ \"e2e-net-01\" \"e2e-net-02\" ];"
"$quarry" apply
if api "$E/cluster/sdn/vnets/e2enet" >/dev/null 2>&1; then echo "FAIL: vnet e2enet still exists"; exit 1; fi
echo "== 6. then the node interfaces go"
expect 2 plan "node = false;"
"$quarry" apply
if iface vmbr9; then echo "FAIL: vmbr9 still exists"; exit 1; fi
rm -rf "$QUARRY_DIR"
echo "e2e net: ok"
