# 0007: quarry runs on bedrock

Date: 2026-12-11. Status: accepted.

## Context
quarry, slate and outcrop are OpenTofu tools with the same core: build the config with Nix, plan
it, guard the plan, apply the saved plan only, keep the state. quarry had its own copy. A second
copy for each tool would drift. bedrock (github.com/0mega24/bedrock) is that core, taken from
quarry.

## Decision
- New flake input `bedrock` (follows our nixpkgs) and new Go module
  `github.com/0mega24/bedrock`.
- `lib` is `bedrock.lib.mkTool { name = "quarry"; schema; checks; render; }` plus `seedImage`.
  `evaluate`, `plan`, `config` and the error text stay.
- `cmd/quarry` calls `tool.Main`. The core owns plan, apply, the import guard and `state`.
  quarry adds hooks (fill, adoption and move checks, its guards, import noise) and the commands
  `move` and `adopt`.
- Raw layer: `quarry.resources`, `quarry.data`, `quarry.imports` take any provider object as
  plain JSON next to the typed options. A raw object with the name of a typed one is an error.
- Rule: a check only catches what the API would refuse (or what quarry's own render needs).
  A check that only limits what the API allows is removed. The raw layer is the way out for
  what the typed options do not express.
- Work folder: `${XDG_STATE_HOME:-$HOME/.local/state}/quarry`; `QUARRY_DIR` still overrides.
  Before: `.quarry` in the current folder.

## Consequences
- The data schema does not change, except the raw options. nixos needs no change.
- The fill of import noise now runs after `tofu init` and before `tofu plan`, not before
  `nix build`.
- `quarry plan` and `apply` no longer check that PROXMOX_VE_* is set at the start; the guards
  that need the API still fail with their own message.
- An old `.quarry` folder is not moved. Use `QUARRY_DIR=.quarry` or move it once.
- A change of the core is a change in bedrock first; quarry pins a bedrock version in go.mod and
  flake.lock.
