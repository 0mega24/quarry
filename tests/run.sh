#!/usr/bin/env bash
# Fast tests (no cluster): the bad and good fixtures and the golden files through bedrock's harness,
# then the tests that only quarry has. UPDATE=1 rewrites the golden files.
set -euo pipefail
cd "$(dirname "$0")/.."
fails=0

# Evaluates quarry's lib from the working tree.
lib='(builtins.getFlake (toString ./.)).lib'

# bad/*.nix, good/*.nix and tofu validate of every golden file.
nix run --inputs-from . bedrock#fixtures -- "$lib" tests/fixtures tests/golden || fails=$((fails + 1))

# The deprecated adopt = true plans as origin = "adopted" and warns.
f=tests/fixtures/deprecated/adopt-vm.nix
got=$(nix eval --json --impure --expr "($lib).plan [ $(realpath "$f") ]" 2>&1 || true)
if grep -qF 'guest option adopt is deprecated; use origin = "adopted"' <<<"$got" &&
  diff -q tests/golden/adopt-vm.json <(tail -1 <<<"$got" | jq -S .) >/dev/null; then
  echo "ok   $f"
else
  echo "FAIL $f: want the warning and tests/golden/adopt-vm.json, got:"; tail -3 <<<"$got"; fails=$((fails + 1))
fi

# A renamed container moves in the state and updates in place (its hostname), with no replace. The
# state is a minimal one of the container under its old name; the plan reads nothing from a cluster.
if command -v tofu >/dev/null; then
  work=$(mktemp -d)
  jq '{terraform, provider, moved: [.moved[0]],
      resource: {proxmox_virtual_environment_container: .resource.proxmox_virtual_environment_container}}
    | del(.resource[][].depends_on)' tests/golden/rename-lxc.json >"$work/main.tf.json"
  cp tests/rename/ct-old.tfstate "$work/terraform.tfstate"
  got=$(PROXMOX_VE_ENDPOINT=https://127.0.0.1:1/ PROXMOX_VE_API_TOKEN='test@pam!test=0' bash -c "
    tofu -chdir='$work' init -input=false >/dev/null &&
    tofu -chdir='$work' plan -refresh=false -input=false -no-color -out=p >/dev/null &&
    tofu -chdir='$work' show -json p" 2>&1 | tail -1 | jq -c '[.resource_changes[] | [.address, .previous_address] + .change.actions]' 2>&1 || true)
  want='[["proxmox_virtual_environment_container.ct-new","proxmox_virtual_environment_container.ct-old","update"]]'
  if [[ $got == "$want" ]]; then
    echo "ok   renamed container plans as a move and an update in place"
  else
    echo "FAIL renamed container plan: want $want, got: $got"; fails=$((fails + 1))
  fi
  rm -rf "$work"
else
  echo "skip renamed container plan: no tofu (run in nix develop)"
fi

# A btrfs subvolume at or under /nix/store would hide the store the image puts in its parent.
want="quarry.vm.btrfsSubvolumes: /nix/store must stay in the / or /nix subvolume"
got=$(nix eval --raw --impure --expr "
  let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
  in (nixpkgs.lib.nixosSystem {
    system = \"x86_64-linux\";
    modules = [ ./modules/proxmox-vm.nix {
      system.stateVersion = \"26.11\";
      quarry.vm = { rootFsType = \"btrfs\"; btrfsSubvolumes = { \"/\" = \"@\"; \"/nix/store\" = \"@store\"; }; };
    } ];
  }).config.system.build.toplevel.drvPath" 2>&1 || true)
if grep -qF -- "$want" <<<"$got"; then
  echo "ok   btrfs subvolume on /nix/store is refused"
else
  echo "FAIL btrfs subvolume on /nix/store: want '$want', got:"; tail -3 <<<"$got"; fails=$((fails + 1))
fi

# With immutable users (srvos, userborn) /etc/passwd is read-only: cloud-init must not manage users,
# or its users-groups step fails (passwd -l root) and cloud-init.service fails on every boot.
# Proxmox's user-data names root as the default user, so the step itself must not run.
got=$(nix eval --json --impure --expr "
  let nixpkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs;
  in (nixpkgs.lib.nixosSystem {
    system = \"x86_64-linux\";
    modules = [ ./modules/proxmox-vm.nix {
      system.stateVersion = \"26.11\";
      users.mutableUsers = false;
    } ];
  }).config.services.cloud-init.settings.cloud_init_modules" 2>&1 || true)
if [[ $got == *growpart* && $got != *users-groups* ]]; then
  echo "ok   immutable users: cloud-init runs no users-groups"
else
  echo "FAIL immutable users: want cloud_init_modules without users-groups, got: $got"; fails=$((fails + 1))
fi

# The VM seed image of each root file system type must evaluate (nix build of them is in e2e).
for img in e2e-vm-image e2e-vm-image-xfs e2e-vm-image-btrfs; do
  if got=$(nix eval --raw ".#$img.drvPath" 2>&1); then
    echo "ok   .#$img"
  else
    echo "FAIL .#$img:"; sed 's/^/     /' <<<"$got" | tail -5; fails=$((fails + 1))
  fi
done

[[ $fails == 0 ]] || { echo "$fails failed"; exit 1; }
