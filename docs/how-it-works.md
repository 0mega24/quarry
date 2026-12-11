# How it works

quarry is three things that work in a line: a Nix library that turns your data into an OpenTofu
configuration, OpenTofu itself with the bpg/proxmox provider, and a small command-line tool that
runs them and adds the guards.

```
your .nix files
   │  quarry.lib.config: check the data, build the guest images
   ▼
main.tf.json  (an OpenTofu configuration, made by Nix)
   │  quarry plan: tofu init, refresh, plan, guards
   ▼
plan.bin  (the saved plan, with the hash of main.tf.json)
   │  quarry apply: same hash? then tofu apply plan.bin
   ▼
Proxmox API  (HTTPS, port 8006, one API token)
```

## 1. Your data

You describe the cluster as Nix options under `quarry`: `quarry.nodes`, `quarry.storage`,
`quarry.guests`, `quarry.sdn`, `quarry.firewall`, `quarry.access`, `quarry.backups` and
`quarry.retired`. Every option is listed in the [option reference](reference/options-intro.md).

The options are a normal Nix module system (`lib.evalModules`), the same machinery NixOS uses. So a
wrong type or a missing value stops with a message that names the field, and you can split the data
over as many files as you like: one file per guest is the usual pattern.

## 2. Checks

Some mistakes are not about one field but about how fields fit together: a guest on a node that is
not listed, two guests with the same VMID or MAC address, a disk on a storage the node does not
have, a firewall rule that names a group that does not exist. `lib/checks.nix` looks for all of
them at once, and quarry stops with the whole list before anything reaches OpenTofu. The full list
is in [Checks and guards](reference/checks.md).

## 3. The OpenTofu configuration

`lib/tofu.nix` writes one OpenTofu resource for each thing in the data: a
`proxmox_virtual_environment_vm` for a VM, a `proxmox_virtual_environment_file` for its seed image,
a `proxmox_storage_zfspool` for a ZFS storage, and so on. The result is `main.tf.json`, a plain JSON
file. It is built by Nix, so building it also builds every guest image it names.

quarry writes this JSON itself instead of using terranix: one module system (its own), and the
mapping from each option to the provider's fields is in one file you can read.

## 4. quarry plan

`quarry plan .#proxmox` (or whatever flake output holds `quarry.lib.config`):

1. builds the configuration with `nix build`, and copies `main.tf.json` into the work folder
   (`${XDG_STATE_HOME:-$HOME/.local/state}/quarry` by default, or `$QUARRY_DIR`);
2. runs `tofu init` (the provider is part of the Nix build, so nothing is downloaded);
3. runs a refresh-only plan to read what really exists, and looks for
   [moves OpenTofu cannot make](guides/storage-moves-ha.md);
4. runs `tofu plan` and saves the plan;
5. runs the guards on the saved plan (below);
6. writes the hash of `main.tf.json` next to the plan.

It exits 0 when there is nothing to change, 2 when it saved a plan with changes, and 1 on an error
or a refusal.

## 5. The guards

OpenTofu would happily do things that are almost never what you want on a cluster. quarry reads
the saved plan and refuses it when it:

- destroys or replaces a guest whose name is not in `quarry.retired`;
- creates a guest with a VMID that is already in use (the provider would otherwise take that guest
  over);
- detaches a disk from an existing VM (a removed mount, or a changed slot), which would lose its
  data;
- changes node network interfaces and guests in the same plan (a network reload can cut the node
  off in the middle).

## 6. quarry apply

`quarry apply` checks that `main.tf.json` still has the hash the plan was made for, then runs
`tofu apply` on the saved plan. It never plans again by itself, so what is applied is exactly what
you read.

## What lives where

| Thing | Where |
|---|---|
| Your data and the guests' NixOS configs | your git repository |
| quarry (library, CLI, VM module) | a flake input |
| `main.tf.json`, the OpenTofu state, the saved plan | the work folder, not in git |
| The API token | the environment (`PROXMOX_VE_API_TOKEN`), never in the data |
| Seed images | the Nix store, then uploaded to the node's storage |

The state is the only file that is not rebuilt from git. Keeping it safe for a real cluster is an
open decision (where it lives and how it is encrypted).
