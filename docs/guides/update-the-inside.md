# Change what runs inside

Change a guest's NixOS config (packages, services, users, files) after quarry made the guest.

quarry makes the box once and then leaves the inside alone. The inside is updated with deploy-rs
(or any other NixOS deploy tool).

## Before you start

- The guest runs and you can reach it with SSH as root.
- deploy-rs is in your flake inputs and your dev shell.

## 1. Add the deploy target

In `flake.nix`:

```nix
deploy.nodes.web-01 = {
  hostname = "10.99.0.30";
  sshUser = "root";
  sshOpts = [ "-J" "quarry@10.77.0.31" ];      # only when the guest network is behind the node
  profiles.system.path = deploy-rs.lib.x86_64-linux.activate.nixos web-01;
};
```

## 2. Deploy

Edit the guest's NixOS config, then:

```sh
deploy .#web-01
```

deploy-rs builds the new system, copies it to the guest over SSH, and switches to it. If the guest
does not answer after the switch, it rolls back by itself.

## Check it worked

```sh
quarry plan .#proxmox     # still No changes: the inside is not quarry's
```

Then look at the change on the guest, for example with `systemctl status <service>`.

## What is in which layer

| Change | Tool |
|---|---|
| Packages, services, users, files, the kernel of a VM | deploy-rs |
| Cores, memory, disk size, a new disk, the network card, the node | quarry |
| The seed image | Nobody: a new image is used only by a new guest |

After a quarry change to a VM disk (a new mount), deploy the NixOS config that mounts it.
[Box and inside](../box-and-inside.md) explains the split.
