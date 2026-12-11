# Commands

quarry has five commands: `plan`, `apply` and `state` come from
[bedrock](../../spec/decisions/0007-bedrock.md); `move` and `adopt` are quarry's own. All of them
use the work folder `${XDG_STATE_HOME:-$HOME/.local/state}/quarry`, or the folder in `$QUARRY_DIR`.
Before bedrock it was `.quarry/` in the current directory: move that folder once, or set
`QUARRY_DIR=.quarry`.

They read the Proxmox connection from the environment, the same variables the bpg/proxmox provider
uses:

| Variable | Example | Needed |
|---|---|---|
| `PROXMOX_VE_ENDPOINT` | `https://10.77.0.31:8006/` | always |
| `PROXMOX_VE_API_TOKEN` | `quarry@pve!ops=…` | always |
| `PROXMOX_VE_INSECURE` | `true` | only for a self-signed certificate |

## quarry plan NIX-BUILD-ARGS...

Builds the configuration with `nix build NIX-BUILD-ARGS...`, plans it with OpenTofu, runs the
guards, and saves the plan when it has changes.

```sh
quarry plan .#proxmox
quarry plan --impure --expr '…'     # anything nix build accepts
```

| Exit | Meaning |
|---|---|
| 0 | Nothing to change. No plan is saved. |
| 2 | A plan with changes is saved. Read it, then `quarry apply`. |
| 1 | An error, a refusal by a guard, or moves that `quarry move` must make first. |
| 64 | A wrong command line. |

## quarry apply

Applies the saved plan, only if `main.tf.json` has not changed since the plan. It takes no
arguments and never plans by itself.

## quarry state

Keeps the OpenTofu state, the one file that git does not have.

| Command | What it does |
|---|---|
| `quarry state save FILE` | Encrypts the state with `sops` (from your `PATH`) into FILE. A failed `sops` never truncates FILE. |
| `quarry state restore FILE` | Decrypts FILE into the work folder. It refuses when a state exists there. |
| `quarry state list`, `show`, `rm`, `mv` ARGS... | Run `tofu state` with the same verb. `rm` and `mv` refuse while a plan or an apply runs. |

## quarry move

Makes the moves the last plan found and OpenTofu cannot make:

- a container volume (root or mount) to another storage: the container is shut down, the volume
  moves, and the container starts again;
- a VM to another node and other storage at once: a live migration with a target storage.

Each move is found again in the live guest before it runs, and a move that is done is taken off the
list, so `quarry move` can be run again after a failure. Then run `quarry plan` again.

## quarry adopt NODE/VMID [NAME]

Reads the guest NODE/VMID through the Proxmox API (read only) and prints its data as a Nix module
with `origin = "adopted"`. NAME is the guest's name in the data; without it, the host name. See
[Adopt a guest](../guides/adopt-a-guest.md).

```sh
quarry adopt pve-1/241 > hosts/web-01/proxmox.nix
```

| Exit | Meaning |
|---|---|
| 0 | The data expresses the whole guest. |
| 3 | The guest has keys that quarry cannot express. The comment at the top of the file lists them. |
| 1 | An error: no such guest, a guest on another node, or an API error. |
| 64 | A wrong command line. |

## The work folder

`${XDG_STATE_HOME:-$HOME/.local/state}/quarry`, or `$QUARRY_DIR`. It holds:

| File | Written by | What it is |
|---|---|---|
| `main.tf.json` | plan | The OpenTofu configuration, copied from the Nix store |
| `.terraform/`, `.terraform.lock.hcl` | plan (`tofu init`) | OpenTofu's provider links |
| `plan.bin`, `plan.sha256` | plan | The saved plan and the hash of the config it was made for |
| `moves.json` | plan | Moves waiting for `quarry move` |
| `fill.json` | plan | bpg's defaults that apply writes into the state of guests it imports |
| `terraform.tfstate` | apply | What OpenTofu has made. The one file that is not rebuilt from git. |
