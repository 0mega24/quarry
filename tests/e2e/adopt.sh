#!/usr/bin/env bash
# End to end on the testbed (run on dev-02, which reaches 10.77.0.31:8006): make a container (241),
# a VM (242) and a VM as nixmox made them (243: no cloud-init drive, unset balloon, no iothread,
# serial display) through the API, not with quarry; write their data with quarry adopt; the import
# plan changes nothing; apply with a failed fill: the next plan refuses the noise update when the
# fill is lost and fills first when it is there; no guest restarts and no live value changes;
# plan again: no change; a memory change is one in-place update; a wrong node is refused; an
# unmatched key makes quarry adopt exit 3. The guests go at the end.
set -euo pipefail
cd "$(dirname "$0")/../.."

token=$(sed 's/^PVEAPIToken=//' "${QUARRY_TESTBED_TOKEN:-$HOME/.config/quarry/testbed/token}")
export PROXMOX_VE_ENDPOINT=https://10.77.0.31:8006/ PROXMOX_VE_API_TOKEN=$token PROXMOX_VE_INSECURE=true
# The steps grep the plan summary.
export TF_CLI_ARGS_plan=-no-color
mkdir -p "$HOME/.cache"
QUARRY_DIR=$(mktemp -d "$HOME/.cache/quarry-e2e.XXXXXX")
export QUARRY_DIR
echo "work folder: $QUARRY_DIR"

quarry=$(nix build --no-link --print-out-paths .#quarry)/bin/quarry
tarball=$(echo "$(nix build --no-link --print-out-paths .#e2e-lxc-image)"/tarball/*.tar.xz)
E=${PROXMOX_VE_ENDPOINT}api2/json
N=$E/nodes/quarry-pve-1
api() { curl -fsSk -H "Authorization: PVEAPIToken=$token" "$@"; }
expect() {
  local want=$1 got=0
  shift
  "$@" || got=$?
  [[ $got == "$want" ]] || { echo "FAIL: '$*' exited $got, want $want"; exit 1; }
}
# task UPID: wait until a Proxmox task ends; fail unless it ended OK.
task() {
  local upid=$1 st
  for _ in $(seq 120); do
    st=$(api "$N/tasks/$(jq -rn --arg u "$upid" '$u | @uri')/status" | jq -r '.data | "\(.status) \(.exitstatus)"')
    case $st in
    "stopped OK") return ;;
    stopped*) echo "FAIL: task $upid: $st"; exit 1 ;;
    esac
    sleep 2
  done
  echo "FAIL: task $upid did not end"; exit 1
}
# post PATH ARGS...: a POST that starts a task, then wait for it.
post() { task "$(api -X POST "$N/$1" "${@:2}" | jq -r .data)"; }
# remove KIND VMID: stop and destroy a guest if it exists.
remove() {
  if api "$N/$1/$2/status/current" >/dev/null 2>&1; then
    post "$1/$2/status/stop" || true
    post "$1/$2" -X DELETE -G -d purge=1
  fi
}
# plan EXTRA: plan the data of both guests as quarry adopt wrote them, the testbed's nodes and
# storage, and EXTRA (Nix attributes, lib in scope).
data=$HOME/.cache/quarry-e2e-adopt-data
rm -rf "$data"
mkdir -p "$data"
plan() {
  "$quarry" plan --impure --expr "
    let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
        inherit (nixpkgs) lib;
    in (import ./lib { inherit lib; }).config {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [
        {
          quarry.nodes = { quarry-pve-1 = { }; quarry-pve-2 = { }; };
          quarry.storage.local = {
            type = \"dir\";
            external = true;
            content = [ \"images\" \"rootdir\" ];
          };
        }
        $data/lxc.nix
        $data/vm.nix
        $data/bare.nix
        { $1 }
      ];
    }"
}

# A failed earlier run can leave the guests behind; the testbed's VMIDs 241-243 belong to this test.
remove lxc 241
remove qemu 242
remove qemu 243
api -X DELETE "$N/storage/local/content/local:vztmpl%2Fquarry-e2e-adopt.tar.xz" >/dev/null 2>&1 || true

echo "== 1. make the guests without quarry"
api -X POST "$N/storage/local/upload" -F content=vztmpl -F "filename=@$tarball;filename=quarry-e2e-adopt.tar.xz" |
  jq -r .data | { read -r upid; task "$upid"; }
post lxc -d vmid=241 -d ostemplate=local:vztmpl/quarry-e2e-adopt.tar.xz -d hostname=e2e-adopt-lxc \
  -d cores=1 -d memory=512 -d swap=0 -d rootfs=local:4 -d ostype=nixos -d unprivileged=1 \
  --data-urlencode features=nesting=1 -d onboot=1 -d start=1 -d tags=quarry-e2e \
  --data-urlencode startup=order=30,up=10,down=15 \
  --data-urlencode net0=name=eth0,bridge=vmbr1,hwaddr=02:00:00:00:02:41,ip=10.99.0.71/24,gw=10.99.0.1
# The VM starts with the Proxmox defaults for cpu and balloon, which quarry cannot express.
post qemu -d vmid=242 -d name=e2e-adopt-vm -d cores=1 -d memory=512 -d machine=q35 -d bios=ovmf \
  --data-urlencode efidisk0=local:1,efitype=4m -d scsihw=virtio-scsi-single \
  --data-urlencode scsi0=local:4,discard=on,iothread=1 --data-urlencode ide2=local:cloudinit \
  --data-urlencode ipconfig0=ip=10.99.0.72/24,gw=10.99.0.1 \
  --data-urlencode net0=virtio=02:00:00:00:02:42,bridge=vmbr1 -d serial0=socket -d ostype=l26 \
  -d agent=0 -d onboot=1 -d tags=quarry-e2e --data-urlencode startup=order=0
post qemu -d vmid=243 -d name=e2e-adopt-bare -d cores=1 -d memory=512 -d machine=q35 -d bios=ovmf \
  --data-urlencode efidisk0=local:1,efitype=4m,pre-enrolled-keys=0 -d scsihw=virtio-scsi-single \
  --data-urlencode scsi0=local:4,discard=on,ssd=1 -d cpu=host -d vga=serial0 \
  --data-urlencode net0=virtio=02:00:00:00:02:43,bridge=vmbr1 -d serial0=socket -d ostype=l26 \
  -d agent=1 -d onboot=0 -d tags=quarry-e2e
api -X DELETE "$N/storage/local/content/local:vztmpl%2Fquarry-e2e-adopt.tar.xz" >/dev/null

echo "== 2. quarry adopt lists what it cannot express and exits 3"
expect 3 "$quarry" adopt quarry-pve-1/242 >"$data/vm.nix"
grep -q "^#   cpu: unset" "$data/vm.nix" ||
  { echo "FAIL: no unmatched cpu:"; head -8 "$data/vm.nix"; exit 1; }
echo "== 3. the guest is made to match first; then quarry adopt writes the data of both"
api -X PUT "$N/qemu/242/config" -d cpu=kvm64 -d balloon=0 >/dev/null
post qemu/242/status/start
post qemu/243/status/start
"$quarry" adopt quarry-pve-1/241 >"$data/lxc.nix"
"$quarry" adopt quarry-pve-1/242 >"$data/vm.nix"
"$quarry" adopt quarry-pve-1/243 >"$data/bare.nix"
cat "$data/lxc.nix" "$data/vm.nix" "$data/bare.nix"
grep -q "order = 30;" "$data/lxc.nix" && grep -q "order = 0;" "$data/vm.nix" ||
  { echo "FAIL: no startup order in the adopted data"; exit 1; }
for want in "balloonMiB = null;" "cloudInit = false;" 'vga = "serial0";' "iothread = false;"; do
  grep -qF "$want" "$data/bare.nix" || { echo "FAIL: no '$want' in the data of 243"; exit 1; }
done
# live: a guest's config without the keys Proxmox changes by itself.
live() { api "$N/$1/config" | jq -S '.data | del(.digest, .meta, .vmgenid, .smbios1)'; }
live lxc/241 >"$data/lxc-before.json"
live qemu/242 >"$data/vm-before.json"
live qemu/243 >"$data/bare-before.json"

echo "== 4. an import that also changes the guest is refused, with the attribute"
(
  QUARRY_DIR=$(mktemp -d "$HOME/.cache/quarry-e2e.XXXXXX")
  export QUARRY_DIR
  out=$(plan "quarry.guests.e2e-adopt-vm.memoryMiB = lib.mkForce 1024;" 2>&1) && { echo "FAIL: planned"; exit 1; }
  grep -q "refusing to import objects and change them" <<<"$out" && grep -q '"dedicated":1024' <<<"$out" ||
    { echo "FAIL: no import refusal:"; tail -5 <<<"$out"; exit 1; }
  rm -rf "$QUARRY_DIR"
) || exit 1
echo "== 5. a wrong node in the data is refused before the import"
(
  QUARRY_DIR=$(mktemp -d "$HOME/.cache/quarry-e2e.XXXXXX")
  export QUARRY_DIR
  out=$(plan "quarry.guests.e2e-adopt-lxc.node = lib.mkForce \"quarry-pve-2\";" 2>&1) && { echo "FAIL: planned"; exit 1; }
  grep -q "guest e2e-adopt-lxc: VMID 241 is on node quarry-pve-1, not quarry-pve-2" <<<"$out" ||
    { echo "FAIL: no node refusal:"; tail -5 <<<"$out"; exit 1; }
  rm -rf "$QUARRY_DIR"
) || exit 1

echo "== 6. the import plan of the generated data: imports, nothing added, changed on the guest or destroyed"
out=$(plan "" 2>&1) && rc=0 || rc=$?
echo "$out" | grep -E "^Plan:|refusing" || true
[[ $rc == 2 ]] || { echo "FAIL: plan exited $rc, want 2"; tail -20 <<<"$out"; exit 1; }
# quarry plans again with bpg's written-out defaults held; the saved plan is the last one.
grep "^Plan:" <<<"$out" | tail -1 | grep -q "Plan: 3 to import, 0 to add, 0 to change, 0 to destroy" ||
  { echo "FAIL: not an import-only plan"; exit 1; }
# run KIND/VMID: the guest's process and how long it runs; a restart changes both.
run() { api "$N/$1/status/current" | jq -r '.data | "\(.pid) \(.uptime)"'; }
lxc_run=$(run lxc/241)
vm_run=$(run qemu/242)
bare_run=$(run qemu/243)
echo "== 6a. an apply whose fill fails keeps fill.json"
cp "$QUARRY_DIR/fill.json" "$data/fill.json"
echo x >"$QUARRY_DIR/fill.json"
expect 1 "$quarry" apply
echo "== 6b. with fill.json lost, the plan refuses the noise update of the adopted guests"
rm "$QUARRY_DIR/fill.json"
out=$(plan "" 2>&1) && { echo "FAIL: planned"; exit 1; }
grep -q "refusing to update adopted guests in import noise only" <<<"$out" ||
  { echo "FAIL: no noise refusal:"; tail -5 <<<"$out"; exit 1; }
echo "== 6c. with fill.json back, the plan fills the state first and has no changes"
cp "$data/fill.json" "$QUARRY_DIR/fill.json"
expect 0 plan ""
[[ ! -e $QUARRY_DIR/fill.json ]] || { echo "FAIL: fill.json is still there"; exit 1; }
echo "== 6d. the import did not restart a guest"
for g in "lxc/241 $lxc_run" "qemu/242 $vm_run" "qemu/243 $bare_run"; do
  read -r path pid up <<<"$g"
  read -r pid2 up2 <<<"$(run "$path")"
  [[ $pid2 == "$pid" && $up2 -ge $up ]] ||
    { echo "FAIL: the apply restarted $path (pid $pid -> $pid2, uptime $up -> $up2)"; exit 1; }
done
echo "== 7. the apply kept every live value"
for g in lxc/241:lxc qemu/242:vm qemu/243:bare; do
  live "${g%%:*}" >"$data/${g##*:}-after.json"
  diff "$data/${g##*:}-before.json" "$data/${g##*:}-after.json" || { echo "FAIL: the apply changed ${g%%:*}"; exit 1; }
done
echo "== 8. plan again: no changes"
expect 0 plan ""
echo "== 9. a memory change in the data is one in-place update"
out=$(plan "quarry.guests.e2e-adopt-lxc.memoryMiB = lib.mkForce 1024;" 2>&1) && rc=0 || rc=$?
[[ $rc == 2 ]] && grep -q "Plan: 0 to add, 1 to change, 0 to destroy" <<<"$out" ||
  { echo "FAIL: not one update (exit $rc)"; tail -20 <<<"$out"; exit 1; }
"$quarry" apply
[[ $(api "$N/lxc/241/config" | jq -r .data.memory) == 1024 ]] || { echo "FAIL: memory of 241 is not 1024"; exit 1; }
expect 0 plan "quarry.guests.e2e-adopt-lxc.memoryMiB = lib.mkForce 1024;"

echo "== 10. clean up (the guests are not retired through quarry: the test made them)"
remove lxc 241
remove qemu 242
remove qemu 243
rm -rf "$QUARRY_DIR" "$data"
echo "e2e adopt: ok"
