# Change what runs inside

quarry makes the box once and then leaves the inside alone. To change a guest's NixOS config, use
deploy-rs:

```sh
deploy .#web-01
```

deploy-rs builds the new system, copies it to the guest over SSH, and switches to it. If the guest
does not answer after the switch, it rolls back by itself.

The deploy target in `flake.nix`:

```nix
deploy.nodes.web-01 = {
  hostname = "10.99.0.30";
  sshUser = "root";
  sshOpts = [ "-J" "quarry@10.77.0.31" ];      # only when the guest network is behind the node
  profiles.system.path = deploy-rs.lib.x86_64-linux.activate.nixos web-01;
};
```

## What is in which layer

| Change | Tool |
|---|---|
| Packages, services, users, files, the kernel of a VM | deploy-rs |
| Cores, memory, disk size, a new disk, the network card, the node | quarry |
| The seed image | Nobody: a new image is used only by a new guest |

After a quarry change to a VM disk (a new mount), deploy the NixOS config that mounts it.
