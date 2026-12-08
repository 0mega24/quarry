# Nested virtualisation: a VM that runs VMs

A VM can run KVM itself (for example a Proxmox or a NixOS test machine inside a VM) only when its
virtual CPU shows the hardware virtualisation flag: `vmx` (Intel) or `svm` (AMD). Proxmox's default
CPU type hides it. Set the CPU type to `host` to give the VM the node's real CPU:

```nix
quarry.guests.builder-01 = {
  kind = "vm";
  # ...
  cpuType = "host";
};
```

`cpuType` is any QEMU CPU type that Proxmox knows (`host`, `x86-64-v3`, ...). When it is not set,
Proxmox uses its default.

## What the node needs

The node itself must allow nested KVM. On the node:

```
grep -c -E 'vmx|svm' /proc/cpuinfo                 # more than 0
cat /sys/module/kvm_intel/parameters/nested       # Y (on AMD: kvm_amd)
```

If `nested` is `N`, enable it with `options kvm_intel nested=1` (or `kvm_amd`) in
`/etc/modprobe.d/kvm.conf` and reboot the node. If the node is itself a VM, its own host must also
give it the `host` CPU type.

## Check inside the VM

```
ls -l /dev/kvm
grep -c -E 'vmx|svm' /proc/cpuinfo
```

## Things to know

- `host` ties the VM to the node's CPU model. Live migration works only to nodes with the same CPU.
  On a cluster with mixed CPUs, use a named model that every node supports.
- A new `cpuType` needs a restart of the VM (QEMU sets the CPU at start).
