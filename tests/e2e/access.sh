#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): a role, a group, a user,
# two ACLs and a pool with a container; then a role change in place; then all of it removed.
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

# plan ARGS: the extra access.nix arguments for this step, as Nix text.
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
    in (import ./lib { inherit (nixpkgs) lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [ (import ./tests/e2e/access.nix { image = \"$image\"; $1 }) ];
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
# acl PATH ROLE UGID: the ACL list has that entry.
acl() {
  api "$E/access/acl" | jq -e --arg p "$1" --arg r "$2" --arg u "$3" \
    'any(.data[]; .path == $p and .roleid == $r and .ugid == $u)' >/dev/null
}

# A failed earlier run can leave its container and access objects behind.
if api "$E/nodes/quarry-pve-1/lxc/207/status/current" >/dev/null 2>&1; then
  echo "removing container 207 left by an earlier run"
  api -X POST "$E/nodes/quarry-pve-1/lxc/207/status/stop" >/dev/null || true
  sleep 10
  api -X DELETE "$E/nodes/quarry-pve-1/lxc/207?purge=1" >/dev/null
  sleep 5
fi
api -X DELETE "$E/pools/e2epool" >/dev/null 2>&1 || true
api -X DELETE "$E/access/users/e2euser@pve" >/dev/null 2>&1 || true
api -X DELETE "$E/access/groups/e2eops" >/dev/null 2>&1 || true
api -X DELETE "$E/access/roles/e2erole" >/dev/null 2>&1 || true

echo "== 1. create: role, group, user, ACLs, pool with container 207"
expect 2 plan ""
"$quarry" apply
api "$E/access/roles/e2erole" | jq -e '.data | keys == ["VM.Audit"]' >/dev/null || { echo "FAIL: role e2erole"; exit 1; }
api "$E/access/users/e2euser@pve" | jq -e '.data.groups == ["e2eops"]' >/dev/null || { echo "FAIL: user e2euser@pve"; exit 1; }
acl /pool/e2epool e2erole e2eops || { echo "FAIL: no ACL for group e2eops"; exit 1; }
acl / PVEAuditor e2euser@pve || { echo "FAIL: no ACL for user e2euser@pve"; exit 1; }
api "$E/pools/e2epool" | jq -e 'any(.data.members[]; .vmid == 207)' >/dev/null || { echo "FAIL: 207 is not in pool e2epool"; exit 1; }
echo "== 2. a second plan has no change"
expect 0 plan ""
echo "== 3. a role change is made in place"
expect 2 plan 'privileges = [ "VM.Audit" "VM.Console" ];'
"$quarry" apply
api "$E/access/roles/e2erole" | jq -e '.data | keys == ["VM.Audit", "VM.Console"]' >/dev/null || { echo "FAIL: role e2erole not changed"; exit 1; }
expect 0 plan 'privileges = [ "VM.Audit" "VM.Console" ];'
echo "== 4. retired: the container and the access objects go"
expect 2 plan "guest = false; retired = [ \"e2e-acc-01\" ];"
"$quarry" apply
for p in pools/e2epool access/users/e2euser@pve access/groups/e2eops access/roles/e2erole; do
  if api "$E/$p" >/dev/null 2>&1; then echo "FAIL: $p still exists"; exit 1; fi
done
if acl / PVEAuditor e2euser@pve; then echo "FAIL: the user's ACL is still there"; exit 1; fi
rm -rf "$QUARRY_DIR"
echo "e2e access: ok"
