# 0004: How secrets reach the provider

Date: 2026-12-08. Status: proposed.

## Context
Four things quarry cannot do yet need a secret: user passwords, API tokens (the provider returns
the token secret), PBS storage (its password and fingerprint), and CIFS storage. A value in the Nix
data goes into the Nix store, which every user on the machine can read. A value the provider gets
goes into the OpenTofu state as plain text. The fleet already keeps its secrets in sops files,
encrypted to age keys (nixos roadmap, phase 0).

## Options
1. **sops at plan time, and encrypted state.** The data names a secret, not its value:
   `password = { sops = "secrets/pbs.yaml"; key = "password"; }`. `lib/tofu.nix` writes a
   `sensitive` OpenTofu variable for it. `quarry plan` and `quarry apply` run `sops -d` and give the
   values to OpenTofu as `TF_VAR_*` in the process environment only. The state and the saved plan
   are encrypted with OpenTofu's own state encryption (1.7 and later); its passphrase is one more
   sops value. Cost: sops and an age key on the machine that plans; one new code path in the CLI.
2. **Out of band.** Secrets are set by hand in the Proxmox UI. quarry names PBS storage as
   `external` and has no tokens or passwords. Cost: nothing to build; these objects are not data,
   and a rebuilt cluster needs the manual steps again.
3. **Option 1 without state encryption.** The state file is only on the admin machine, mode 0600.
   Cost: smaller; a copy of the state (backup, sync) leaks the secrets.

## Proposal
Option 1. It keeps one secret store for the fleet, keeps secrets out of the Nix store, and the
state encryption is also what decision 0003 (where the state lives) needs.

## Consequences (if accepted)
- The quarry wrapper gets `sops` in its PATH (a new runtime tool, from nixpkgs).
- A token resource writes its secret to the encrypted state only; giving it to a consumer (for
  example a sops file for a service) is a separate step, not part of this decision.
- The testbed needs a test age key and a sops file in `~/.config/quarry/testbed/`, not in git.
