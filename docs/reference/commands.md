# Commands

quarry has three commands. All of them use the work folder `.quarry/` in the current directory, or
the folder in `$QUARRY_DIR`.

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

## quarry move

Makes the moves the last plan found and OpenTofu cannot make:

- a container volume (root or mount) to another storage: the container is shut down, the volume
  moves, and the container starts again;
- a VM to another node and other storage at once: a live migration with a target storage.

Each move is found again in the live guest before it runs, and a move that is done is taken off the
list, so `quarry move` can be run again after a failure. Then run `quarry plan` again.

## The work folder

| File | Written by | What it is |
|---|---|---|
| `main.tf.json` | plan | The OpenTofu configuration, copied from the Nix store |
| `.terraform/`, `.terraform.lock.hcl` | plan (`tofu init`) | OpenTofu's provider links |
| `plan.bin`, `plan.sha256` | plan | The saved plan and the hash of the config it was made for |
| `moves.json` | plan | Moves waiting for `quarry move` |
| `terraform.tfstate` | apply | What OpenTofu has made. The one file that is not rebuilt from git. |
