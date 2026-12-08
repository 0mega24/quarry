#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): DNS, time zone,
# /etc/hosts and an apt repository on quarry-pve-3 changed, put back, then left to the node.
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

# plan ARGS: the extra node.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/node.nix { $1 }) ];
    }"
}
expect() {
  local want=$1 got=0
  shift
  "$@" || got=$?
  [[ $got == "$want" ]] || { echo "FAIL: '$*' exited $got, want $want"; exit 1; }
}
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
N=${PROXMOX_VE_ENDPOINT}api2/json/nodes/quarry-pve-3
# node TZ DNS2 HOST NOSUB: the node has time zone TZ, second name server DNS2 (or none), a hosts
# line for 10.99.0.250 (true/false) and the no-subscription repository on (1) or off (0).
node() {
  api "$N/time" | jq -e --arg z "$1" '.data.timezone == $z' >/dev/null || { echo "time zone is not $1"; return 1; }
  api "$N/dns" | jq -e --arg d "$2" '(.data.dns2 // "") == $d' >/dev/null || { echo "dns2 is not '$2'"; return 1; }
  api "$N/hosts" | jq -e --argjson h "$3" '(.data.data | contains("10.99.0.250")) == $h' >/dev/null || { echo "hosts line: not $3"; return 1; }
  api "$N/apt/repositories" | jq -e --argjson e "$4" \
    'any(.data.files[].repositories[]; (.Components | index("pve-no-subscription")) and .Enabled == $e)' >/dev/null ||
    { echo "no-subscription is not $4"; return 1; }
}

echo "== 1. changed: time zone, a second name server, a hosts line, no-subscription off"
expect 2 plan "changed = true;"
"$quarry" apply
node Europe/Berlin 9.9.9.9 true 0 || { echo "FAIL: step 1"; exit 1; }
echo "== 2. a second plan has no change"
expect 0 plan "changed = true;"
echo "== 3. put back as the testbed has it"
expect 2 plan ""
"$quarry" apply
node Etc/UTC "" false 1 || { echo "FAIL: step 3"; exit 1; }
expect 0 plan ""
echo "== 4. settings removed from the data: the node keeps them"
expect 2 plan "settings = false;"
"$quarry" apply
node Etc/UTC "" false 1 || { echo "FAIL: step 4"; exit 1; }
rm -rf "$QUARRY_DIR"
echo "e2e node: ok"
