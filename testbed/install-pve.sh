#!/usr/bin/env bash
# Runs as root on one Debian 13 testbed node: install-pve.sh PHASE NAME IP.
# "phase1" adds the Proxmox repo and kernel; "phase2" (after a reboot into that kernel) installs
# proxmox-ve; "net" writes and applies the network config (safe to run again).
# Steps follow the Proxmox wiki "Install Proxmox VE on Debian 13 Trixie".
set -euo pipefail
PHASE=$1 NAME=$2 IP=$3
export DEBIAN_FRONTEND=noninteractive
# Wait for another apt (unattended-upgrades) instead of failing on its lock.
echo 'DPkg::Lock::Timeout "300";' >/etc/apt/apt.conf.d/99-quarry-lock

phase1() {
  hostnamectl set-hostname "$NAME"
  # Proxmox needs the host name to resolve to the node's own address, not 127.0.1.1.
  sed -i "/[[:space:]]$NAME\$/d;/127.0.1.1/d" /etc/hosts
  echo "$IP $NAME.lab.omega24.dev $NAME" >>/etc/hosts
  # cloud-init would rewrite /etc/hosts and the network at each boot (Proxmox's cloud-init data
  # sets manage_etc_hosts). Its first-boot work is done, so it is off from now on.
  touch /etc/cloud/cloud-init.disabled

  curl -fsSL https://enterprise.proxmox.com/debian/proxmox-archive-keyring-trixie.gpg \
    -o /usr/share/keyrings/proxmox-archive-keyring.gpg
  cat >/etc/apt/sources.list.d/pve-install-repo.sources <<'EOF'
Types: deb
URIs: http://download.proxmox.com/debian/pve
Suites: trixie
Components: pve-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF
  # The cloud image boots by BIOS from scsi0; without this, grub-pc stops to ask for the disk.
  echo "grub-pc grub-pc/install_devices multiselect /dev/sda" | debconf-set-selections
  dpkg --configure -a
  apt-get update -q
  apt-get full-upgrade -yq
  apt-get install -yq proxmox-default-kernel
}

phase2() {
  echo "postfix postfix/main_mailer_type select Local only" | debconf-set-selections
  echo "postfix postfix/mailname string $NAME.lab.omega24.dev" | debconf-set-selections
  apt-get install -yq proxmox-ve postfix open-iscsi chrony
  apt-get remove -yq linux-image-amd64 'linux-image-6.12*' os-prober || true
  update-grub
  rm -f /etc/apt/sources.list.d/pve-enterprise.sources
}

net() {
  local dev mac
  touch /etc/cloud/cloud-init.disabled
  sed -i "/[[:space:]]$NAME\$/d;/127.0.1.1/d" /etc/hosts
  echo "$IP $NAME.lab.omega24.dev $NAME" >>/etc/hosts
  dev=$(ip -o route show default | awk '{print $5}')
  mac=$(cat "/sys/class/net/$dev/address")
  # netplan named the NIC at each boot; without it the name changes. Pin it by MAC, as
  # Proxmox 9 does (nic0).
  cat >/etc/systemd/network/10-quarry-nic0.link <<EOF
[Match]
MACAddress=$mac
Type=ether

[Link]
Name=nic0
EOF
  # The NIC config moves from cloud-init to /etc/network/interfaces, which Proxmox manages.
  rm -f /etc/network/interfaces.d/50-cloud-init /etc/netplan/50-cloud-init.yaml
  systemctl disable systemd-networkd.service systemd-networkd.socket systemd-resolved.service 2>/dev/null || true
  rm -f /etc/resolv.conf
  printf 'search lab.omega24.dev\nnameserver 10.77.0.1\n' >/etc/resolv.conf
  cat >/etc/network/interfaces <<EOF
auto lo
iface lo inet loopback

auto nic0
iface nic0 inet static
    address $IP/24
    gateway 10.77.0.1
    mtu 1450

# Test guests only: no uplink, NAT out through nic0, no route back from the lab.
auto vmbr1
iface vmbr1 inet static
    address 10.99.0.1/24
    bridge-ports none
    bridge-stp off
    bridge-fd 0
    post-up echo 1 > /proc/sys/net/ipv4/ip_forward
    post-up iptables -t nat -A POSTROUTING -s 10.99.0.0/24 -o nic0 -j MASQUERADE
    post-down iptables -t nat -D POSTROUTING -s 10.99.0.0/24 -o nic0 -j MASQUERADE

# Proxmox SDN writes its zones and vnets here.
source /etc/network/interfaces.d/sdn
EOF
  # pvenetcommit moves a pending interfaces.new over this file at boot; none may be left.
  rm -f /etc/network/interfaces.new
  if [ "$dev" != nic0 ]; then
    # The new name applies at the next boot; up.sh reboots when it sees this marker.
    update-initramfs -u -k all
    touch /run/quarry-reboot
    return
  fi
  for _ in $(seq 30); do ifreload -a 2>/dev/null && break; sleep 2; done
  ip -4 addr show nic0 | grep -q "inet $IP/" || { echo "network config did not apply" >&2; exit 1; }
}

"$PHASE"
