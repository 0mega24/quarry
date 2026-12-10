#!/usr/bin/env bash
# Fast tests (no cluster): each bad fixture must fail with the text on its "# expect:" line;
# each good fixture must generate exactly its golden JSON. UPDATE=1 rewrites the golden files.
set -euo pipefail
cd "$(dirname "$0")/.."
fails=0

# Evaluates quarry's lib from the working tree, with nixpkgs.lib from flake.lock.
eval_fixture() {
  nix eval --json --impure --expr "
    let lib = (builtins.getFlake (toString ./.)).inputs.nixpkgs.lib;
    in $1 (import ./lib { inherit lib; }) [ ./$2 ]" 2>&1
}

for f in tests/fixtures/bad/*.nix; do
  want=$(sed -n '1s/^# expect: //p' "$f")
  [[ -n $want ]] || { echo "FAIL $f: no '# expect:' line"; fails=$((fails + 1)); continue; }
  got=$(eval_fixture '(q: m: (q.plan m))' "$f" || true)
  if grep -qF -- "$want" <<<"$got"; then
    echo "ok   $f"
  else
    echo "FAIL $f: want '$want', got:"; sed 's/^/     /' <<<"$got" | tail -5; fails=$((fails + 1))
  fi
done

for f in tests/fixtures/good/*.nix; do
  golden=tests/golden/$(basename "$f" .nix).json
  if ! got=$(eval_fixture '(q: m: q.plan m)' "$f"); then
    echo "FAIL $f: evaluation failed:"; sed 's/^/     /' <<<"$got" | tail -5; fails=$((fails + 1)); continue
  fi
  got=$(jq -S . <<<"$got")
  if [[ ${UPDATE:-0} == 1 ]]; then
    printf '%s\n' "$got" >"$golden"; echo "upd  $golden"
  elif diff -u "$golden" <(printf '%s\n' "$got") >/tmp/quarry-golden.diff 2>&1; then
    echo "ok   $f"
  else
    echo "FAIL $f: differs from $golden:"; sed 's/^/     /' /tmp/quarry-golden.diff | head -40; fails=$((fails + 1))
  fi
done

# The deprecated adopt = true plans as origin = "adopted" and warns.
f=tests/fixtures/deprecated/adopt-vm.nix
got=$(eval_fixture '(q: m: q.plan m)' "$f" || true)
if grep -qF 'guest option adopt is deprecated; use origin = "adopted"' <<<"$got" &&
  diff -q tests/golden/adopt-vm.json <(tail -1 <<<"$got" | jq -S .) >/dev/null; then
  echo "ok   $f"
else
  echo "FAIL $f: want the warning and tests/golden/adopt-vm.json, got:"; tail -3 <<<"$got"; fails=$((fails + 1))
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

# The golden files must also be valid for the real provider schema (no cluster needed).
if command -v tofu >/dev/null; then
  work=$(mktemp -d)
  for golden in tests/golden/*.json; do
    cp "$golden" "$work/main.tf.json"
    if tofu -chdir="$work" init -input=false >/dev/null && tofu -chdir="$work" validate -no-color >"$work/out" 2>&1; then
      echo "ok   $golden (tofu validate)"
    else
      echo "FAIL $golden: tofu validate:"; sed 's/^/     /' "$work/out" | head -20; fails=$((fails + 1))
    fi
  done
  rm -rf "$work"
else
  echo "skip tofu validate: no tofu (run in nix develop)"
fi

[[ $fails == 0 ]] || { echo "$fails failed"; exit 1; }
