# Install

Add quarry to the flake that holds your cluster data, and get the `quarry` command.

## Before you start

- A Proxmox VE 9 cluster, or one node.
- An API token for a user with the rights to create guests and upload to the storage they use.
- Nix with flakes on the machine you work from. quarry installs nothing on the Proxmox nodes: it
  talks only to the Proxmox API.

## 1. Add the flake input

```nix
inputs.quarry = {
  url = "github:0mega24/quarry";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

A new repo can start from the walkthrough template instead, which has all of this:
`nix flake init -t github:0mega24/quarry#walkthrough` (see [Your first guests](first-guests.md)).

## 2. Make the configuration a package

`quarry plan` builds a package. `quarry.lib.config` makes it from your data modules:

```nix
packages.x86_64-linux.proxmox = quarry.lib.config {
  inherit pkgs;
  modules = [ ./cluster.nix ];
};
```

## 3. Get the command

Put the CLI in your dev shell. It brings OpenTofu with the bpg/proxmox provider on its PATH; Nix is
your own.

```nix
devShells.x86_64-linux.default = pkgs.mkShellNoCC {
  packages = [ quarry.packages.x86_64-linux.quarry ];
};
```

Or run it without a shell: `nix run github:0mega24/quarry -- plan .#proxmox`.

## 4. Say where the cluster is

```sh
export PROXMOX_VE_ENDPOINT=https://<node>:8006/
export PROXMOX_VE_API_TOKEN='user@pve!token=secret'
export PROXMOX_VE_INSECURE=true     # only for a self-signed certificate
```

The variables are the ones the bpg/proxmox provider uses; see [Commands](reference/commands.md).

## Check it worked

```sh
nix develop
quarry --help      # lists plan, apply, move and adopt
```

Next: [Your first guests](first-guests.md), or [Adopt a guest](guides/adopt-a-guest.md) for a
guest that exists already.
