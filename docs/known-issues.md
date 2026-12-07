# Known issues

- nixos-generators is deprecated; images come from nixpkgs `system.build.images` (`proxmox`, `proxmox-lxc`).
- No surveyed public repo has a full Proxmox LXC pipeline: build one guest end to end before widening the design.
- Testbed API token and SSH known_hosts live in ~/.config/quarry/testbed/ on the laptop only. Laptop reaches nxnet only via ProxyJump nixmox-gateway; port 8006 only from dev VMs or through SSH.
