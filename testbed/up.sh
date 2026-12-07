#!/usr/bin/env bash
# Builds the nested Proxmox testbed on vector: Debian 13 cloud VMs, Proxmox VE 9 from its repo,
# one cluster, an API token. Runs from a machine with root SSH to vector and a route to nxnet.
# Safe to run again: each step checks whether it is done. NODES=1 builds only the first node.
set -euo pipefail
cd "$(dirname "$0")"
source ./testbed.env

NODES=${NODES:-3}
SSH_OPTS=(-o ProxyJump="$JUMP" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$STATE/known_hosts")
mkdir -p "$STATE"
chmod 700 "$STATE"

on_vector() { ssh -o BatchMode=yes "$VECTOR" "$@"; }
on_node() { local ip=$1; shift; ssh "${SSH_OPTS[@]}" "$CI_USER@$ip" "$@"; }
wait_ssh() {
  local ip=$1
  for _ in $(seq 60); do
    on_node "$ip" true 2>/dev/null && return 0
    sleep 5
  done
  echo "no SSH to $ip after 5 minutes" >&2
  return 1
}

image() {
  on_vector "set -e; mkdir -p $IMG_DIR; cd $IMG_DIR
    if [ ! -f $IMG_NAME ]; then
      curl -fsSLO $IMG_URL/$IMG_NAME && curl -fsSLO $IMG_URL/SHA512SUMS
      grep ' $IMG_NAME\$' SHA512SUMS | sha512sum -c -
    fi"
}

create_vm() {
  local id=$1 name=$2 ip=$3
  if on_vector "qm status $id" >/dev/null 2>&1; then
    on_vector "qm config $id | grep -q '^name: $name\$'" || { echo "VMID $id exists but is not $name: stop" >&2; exit 1; }
    echo "$name: VM exists"
  else
    echo "$name: create VM $id"
    on_vector "set -e
      qm create $id --name $name --memory $MEM --cores $CORES --cpu host --ostype l26 \
        --machine q35 --scsihw virtio-scsi-single --net0 virtio,bridge=$BRIDGE,mtu=$MTU \
        --serial0 socket --vga serial0 --tags quarry-testbed --onboot 0
      qm set $id --scsi0 $STORAGE:0,import-from=$IMG_DIR/$IMG_NAME,discard=on,iothread=1
      qm disk resize $id scsi0 $DISK
      qm set $id --ide2 $STORAGE:cloudinit --boot order=scsi0 --ciuser $CI_USER \
        --ipconfig0 ip=$ip/24,gw=$GW --nameserver $DNS --searchdomain $SEARCH
      cat > /tmp/quarry-testbed.pub <<'KEY'
$(cat "$PUBKEY")
KEY
      qm set $id --sshkeys /tmp/quarry-testbed.pub
      rm /tmp/quarry-testbed.pub"
  fi
  # Inside the node the disk is /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1 (named after its slot).
  on_vector "qm config $id | grep -q '^scsi1:' ||
    qm set $id --scsi1 $STORAGE:$DATA_DISK_GIB,discard=on,iothread=1"
  on_vector "qm status $id | grep -q running || qm start $id"
}

# The ZFS pool on the data disk. Proxmox storage on top of it is quarry's job (tests use it).
zfs_pool() {
  local name=$1 ip=$2
  on_node "$ip" "sudo zpool list $POOL >/dev/null 2>&1 ||
    sudo zpool create -o ashift=12 $POOL /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1"
  echo "$name: zpool $POOL $(on_node "$ip" "sudo zpool list -Ho size,health $POOL")"
}

install_pve() {
  local name=$1 ip=$2 reboot=0
  wait_ssh "$ip"
  if ! on_node "$ip" 'command -v pveversion >/dev/null'; then
    if ! on_node "$ip" 'uname -r | grep -q pve'; then
      echo "$name: phase 1 (repo, Proxmox kernel)"
      # First boot: cloud-init still runs apt; wait until it is done.
      on_node "$ip" 'sudo cloud-init status --wait >/dev/null || true'
      on_node "$ip" "sudo bash -s phase1 $name $ip" < install-pve.sh
      on_node "$ip" 'sudo systemctl reboot' || true
      sleep 20
      wait_ssh "$ip"
    fi
    echo "$name: phase 2 (proxmox-ve)"
    on_node "$ip" "sudo bash -s phase2 $name $ip" < install-pve.sh
    reboot=1
  fi
  echo "$name: network"
  on_node "$ip" "sudo bash -s net $name $ip" < install-pve.sh
  on_node "$ip" 'test -f /run/quarry-reboot' && reboot=1
  on_node "$ip" 'systemctl is-active -q pve-cluster' || reboot=1
  if [ "$reboot" = 1 ]; then
    on_node "$ip" 'sudo systemctl reboot' || true
    sleep 20
    wait_ssh "$ip"
  fi
  # One unit per is-active call: with several, it passes when any one of them is active.
  local up='systemctl is-active -q pve-cluster && systemctl is-active -q pveproxy'
  for _ in $(seq 30); do on_node "$ip" "$up" && break; sleep 5; done
  on_node "$ip" "$up" || { echo "$name: Proxmox services down" >&2; exit 1; }
  echo "$name: $(on_node "$ip" pveversion)"
}

cluster() {
  local first_ip=${IPS[0]}
  on_node "$first_ip" "sudo pvecm status >/dev/null 2>&1 || sudo pvecm create $CLUSTER"
  # VM seed images are uploaded as import content (quarry M2). Cluster-wide, so once is enough.
  on_node "$first_ip" "sudo pvesm set local --content backup,snippets,rootdir,images,vztmpl,iso,import"
  for i in $(seq 1 $((NODES - 1))); do
    local ip=${IPS[$i]} name=${NAMES[$i]}
    if on_node "$ip" 'sudo pvecm status >/dev/null 2>&1'; then
      echo "$name: in the cluster"
      continue
    fi
    # pvecm add --use_ssh needs root SSH from the new node to the first node.
    local key
    key=$(on_node "$ip" 'sudo bash -c "[ -f /root/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N \"\" -f /root/.ssh/id_ed25519; cat /root/.ssh/id_ed25519.pub"')
    on_node "$first_ip" "echo '$key' | sudo tee -a /root/.ssh/authorized_keys >/dev/null"
    on_node "$ip" "sudo ssh -o StrictHostKeyChecking=accept-new root@$first_ip true && sudo pvecm add $first_ip --use_ssh"
    echo "$name: joined"
  done
}

token() {
  local ip=${IPS[0]}
  [ -s "$STATE/token" ] && { echo "token: exists in $STATE/token"; return; }
  on_node "$ip" "sudo pveum user list --output-format json | grep -q '\"$TOKEN_USER\"' || sudo pveum user add $TOKEN_USER --comment 'quarry tests'
    sudo pveum acl modify / --users $TOKEN_USER --roles Administrator"
  on_node "$ip" "sudo pveum user token add $TOKEN_USER $TOKEN_NAME --privsep 0 --output-format json" |
    jq -r '"PVEAPIToken=" + .["full-tokenid"] + "=" + .value' >"$STATE/token"
  chmod 600 "$STATE/token"
  echo "token: written to $STATE/token"
}

image
for i in $(seq 0 $((NODES - 1))); do create_vm "${IDS[$i]}" "${NAMES[$i]}" "${IPS[$i]}"; done
for i in $(seq 0 $((NODES - 1))); do install_pve "${NAMES[$i]}" "${IPS[$i]}"; done
for i in $(seq 0 $((NODES - 1))); do zfs_pool "${NAMES[$i]}" "${IPS[$i]}"; done
cluster
token
# Smoke test through the API with the token, from the first node (the laptop has no route to 8006).
on_node "${IPS[0]}" "curl -fsSk -H 'Authorization: $(cat "$STATE/token")' https://localhost:8006/api2/json/nodes" |
  jq -r '.data[] | "\(.node) \(.status)"'
