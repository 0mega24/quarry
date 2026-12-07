# quarry

Proxmox guests from Nix data through an OpenTofu plan (bpg provider, terranix). Used by
0mega24/nixos as a flake input; guest data lives there in `hosts/<guest>/proxmox.nix`.
Status: skeleton. Plan: README.md and bd epics. Consumer integration: nixos epic nixos-dev.6.

## Build and test

| Job | Command |
|---|---|
| All targets | `make help` |
| Merge check | `make check` |
| Format / check | `make fmt` / `make fmt-check` (nixfmt) |
| Lint | `make lint` (statix, deadnix) |
| Test | `make test` (`nix flake check`) |

`flake.lock` changes only through `nix flake lock` or `nix flake update <input>`.

## Folder map

See README.md "Planned layout". Folders appear with their first code.

## Rules for this repo

- quarry never applies without a plan shown first. Apply takes a saved plan file.
- Existing guests are adopted with `import` blocks; adoption must plan zero changes.
- Every guest resource has `prevent_destroy`; retire is a separate two-step command.
- No secrets or OpenTofu state in git unless encrypted (OpenTofu state encryption).
- Tests and checks use fixtures only; no test touches a real cluster. A real-cluster plan runs
  only from the consumer repo with a read-only token.
- The data schema is the contract with the consumer: a change needs a decision record and a
  matching change in 0mega24/nixos in the same tandem space (`tdm new <topic> nixos quarry`).
- A decision record is necessary before: a new flake input, a schema change, a new provider,
  where state lives.

## Orchestration (project part)

Worktree: `tdm new <id> quarry`, or with nixos for schema changes. Merge check: `make check`.

## Session start and end

Default.
