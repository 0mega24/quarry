# Nested virtualisation: a VM that runs VMs

Let a VM run KVM itself, for example a Proxmox or a NixOS test machine inside a VM.

A VM can run KVM only when its virtual CPU shows the hardware virtualisation flag: `vmx` (Intel) or
`svm` (AMD). Proxmox's default CPU type hides it. The CPU type `host` gives the VM the node's real
CPU.

## Before you start

The node itself must allow nested KVM. On the node:

```
grep -c -E 'vmx|svm' /proc/cpuinfo                 # more than 0
cat /sys/module/kvm_intel/parameters/nested       # Y (on AMD: kvm_amd)
```

If `nested` is `N`, enable it with `options kvm_intel nested=1` (or `kvm_amd`) in
`/etc/modprobe.d/kvm.conf` and reboot the node. If the node is itself a VM, its own host must also
give it the `host` CPU type.

## 1. Set the CPU type

```nix
quarry.guests.builder-01 = {
  kind = "vm";
  # ...
  cpuType = "host";
};
```

`cpuType` is any QEMU CPU type that Proxmox knows (`host`, `x86-64-v3`, ...). When it is not set,
Proxmox uses its default.

## 2. Plan, apply and restart

```sh
quarry plan .#proxmox
quarry apply
```

A new `cpuType` on an existing VM needs a restart of the VM (QEMU sets the CPU at start).

## Check it worked

Inside the VM:

```
ls -l /dev/kvm
grep -c -E 'vmx|svm' /proc/cpuinfo                 # more than 0
```

## Things to know

- `host` ties the VM to the node's CPU model. Live migration works only to nodes with the same CPU.
  On a cluster with mixed CPUs, use a named model that every node supports.
