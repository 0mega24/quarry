# quarry: plan and apply a Proxmox configuration made by quarry.lib.plan.
#   quarry plan  NIX-BUILD-ARGS...  build the config (quarry.lib.config), init, save a plan
#   quarry apply                    apply the saved plan, only if the data did not change since
# The working folder is $QUARRY_DIR (default .quarry): main.tf.json, state, the saved plan.
# Provider settings come from PROXMOX_VE_ENDPOINT, PROXMOX_VE_API_TOKEN, PROXMOX_VE_INSECURE.
# plan exits 0 when there is nothing to change, 2 when the saved plan has changes, 1 when it refuses
# (a guest to destroy that is not retired, or a guest to create whose VMID is in use).

dir=${QUARRY_DIR:-.quarry}
usage() {
  echo "usage: quarry plan NIX-BUILD-ARGS... | quarry apply" >&2
  exit 64
}
[[ $# -ge 1 ]] || usage
cmd=$1
shift
mkdir -p "$dir"

case $cmd in
plan)
  [[ $# -ge 1 ]] || usage
  # Building the config also builds every guest image it names.
  src=$(nix build --no-link --print-out-paths "$@")
  install -m 0644 "$src" "$dir/main.tf.json"
  rm -f "$dir/plan.bin" "$dir/plan.sha256"
  tofu -chdir="$dir" init -input=false >/dev/null
  set +e
  tofu -chdir="$dir" plan -input=false -detailed-exitcode -out=plan.bin
  code=$?
  set -e
  [[ $code == 0 || $code == 2 ]] || exit "$code"
  if [[ $code == 0 ]]; then
    rm -f "$dir/plan.bin"
    exit 0
  fi
  # A guest is destroyed only when its name is in quarry.retired (prevent_destroy does not
  # cover a resource removed from the config).
  refused=$(tofu -chdir="$dir" show -json plan.bin | jq -r --slurpfile cfg "$dir/main.tf.json" '
    ($cfg[0].locals.quarry_retired // []) as $retired
    | .resource_changes[]
    | select(.type == "proxmox_virtual_environment_container" or .type == "proxmox_virtual_environment_vm")
    | select(.change.actions | index("delete"))
    | select(.name as $n | $retired | index($n) | not)
    | .name')
  if [[ -n $refused ]]; then
    rm -f "$dir/plan.bin"
    echo "quarry: refusing to destroy guests not in quarry.retired: $(echo "$refused" | tr '\n' ' ')" >&2
    exit 1
  fi
  # The provider takes over an existing guest when asked to create one with its VMID, instead of
  # failing. So each VMID to create (not to replace) must be free in the cluster.
  creating=$(tofu -chdir="$dir" show -json plan.bin | jq -r '
    .resource_changes[]
    | select(.type == "proxmox_virtual_environment_container" or .type == "proxmox_virtual_environment_vm")
    | select(.change.actions == ["create"])
    | .change.after.vm_id')
  if [[ -n $creating ]]; then
    : "${PROXMOX_VE_API_TOKEN:?quarry: PROXMOX_VE_API_TOKEN is needed to check that new VMIDs are free}"
    insecure=()
    [[ ${PROXMOX_VE_INSECURE:-false} == true ]] && insecure=(-k)
    used=$(curl -fsS "${insecure[@]}" -H "Authorization: PVEAPIToken=$PROXMOX_VE_API_TOKEN" \
      "${PROXMOX_VE_ENDPOINT%/}/api2/json/cluster/resources?type=vm" | jq -r '.data[].vmid')
    taken=$(comm -12 <(sort -u <<<"$creating") <(sort -u <<<"$used"))
    if [[ -n $taken ]]; then
      rm -f "$dir/plan.bin"
      echo "quarry: refusing to create guests with VMIDs already in use: $(tr '\n' ' ' <<<"$taken")" >&2
      exit 1
    fi
  fi
  sha256sum "$dir/main.tf.json" >"$dir/plan.sha256"
  exit 2
  ;;
apply)
  [[ -f $dir/plan.bin ]] || { echo "quarry: no saved plan with changes; run quarry plan first" >&2; exit 1; }
  sha256sum --quiet -c "$dir/plan.sha256" || { echo "quarry: main.tf.json changed after the plan; plan again" >&2; exit 1; }
  tofu -chdir="$dir" apply -input=false plan.bin
  rm -f "$dir/plan.bin" "$dir/plan.sha256"
  ;;
*) usage ;;
esac
