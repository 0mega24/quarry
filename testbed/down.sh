#!/usr/bin/env bash
# Destroys the testbed VMs on vector. It touches only the VMIDs in testbed.env, and only when the
# VM's name matches, so a reused VMID never deletes a real guest.
set -euo pipefail
cd "$(dirname "$0")"
source ./testbed.env

for i in "${!IDS[@]}"; do
  id=${IDS[$i]} name=${NAMES[$i]}
  if ! ssh -o BatchMode=yes "$VECTOR" "qm status $id" >/dev/null 2>&1; then
    echo "$name: not there"
    continue
  fi
  ssh -o BatchMode=yes "$VECTOR" "qm config $id | grep -q '^name: $name\$'" ||
    { echo "VMID $id is not $name: not touched" >&2; exit 1; }
  ssh -o BatchMode=yes "$VECTOR" "qm stop $id --skiplock 1 >/dev/null 2>&1 || true; qm destroy $id --purge 1"
  echo "$name: destroyed"
done
rm -f "$STATE/token" "$STATE/known_hosts"
