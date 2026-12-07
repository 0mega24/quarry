# quarry design

quarry turns Nix data about a Proxmox cluster into an OpenTofu configuration for the bpg/proxmox
provider, and runs plan and apply on it. Decisions: spec/decisions/. Tasks: bd (M1-M6).

## Scope

| Layer | In quarry | Through |
|---|---|---|
| Guests: LXC and VMs, disks, NICs, cloud-init, start order, pools, tags | yes | `container`, `vm` resources |
| Guest images (NixOS `proxmox-lxc`, `proxmox`) | yes | `file` upload through the API |
| Cluster: storage, SDN, users/roles/ACLs/tokens, firewall, HA, backup jobs, metrics | yes | cluster resources |
| Node: bridges, bonds, VLANs, DNS, hosts, time, apt repos, ZFS disks, PCI mappings | yes; plan-only on a real cluster until proven on the testbed | node resources, `network_applier` |
| Node OS outside the API (packages, kernel flags, `/etc`) | no | out of scope |

## Data flow

```
consumer modules ──► lib.evaluate ──► { errors, tofu }
                     (schema.nix)      errors: checks.nix, a list of strings naming guest and field
                                       tofu:   tofu.nix, OpenTofu JSON (main.tf.json)
quarry plan  ── nix eval ──► main.tf.json ──► tofu init + plan -out ──► saved plan
quarry apply ── tofu apply <saved plan>
```

`lib.plan` is `lib.evaluate` that throws when `errors` is not empty, so a bad file never reaches
OpenTofu.

## Rules

- Plan before apply; apply takes only a saved plan.
- A guest is destroyed only when its name is in `quarry.retired`. `prevent_destroy` blocks
  replacement while the guest is in the data; `quarry plan` reads the saved plan and refuses any
  guest deletion not listed (OpenTofu's guard does not cover a resource removed from the config).
- A guest image only seeds a new guest. After creation the inside belongs to deploy-rs (or a
  similar tool): quarry ignores later image changes, so a NixOS config change never replaces a
  guest. To re-seed, retire the guest and create it again.
- Existing objects are adopted with import blocks; adoption must plan zero changes.
- Node network changes never apply in the same run as guest changes (M3).
- Provider settings come from the environment (`PROXMOX_VE_ENDPOINT`, `PROXMOX_VE_API_TOKEN`,
  `PROXMOX_VE_INSECURE`), never from the data.

## Tests

| Kind | Where | What |
|---|---|---|
| Schema checks | `tests/fixtures/bad/*.nix`, `make test` | each file names the error it must produce (`# expect: ...`) |
| Generation | `tests/fixtures/good/*.nix` + `tests/golden/*.json`, `make test` | generated JSON equals the golden file (`UPDATE=1` rewrites it) |
| End to end | `tests/e2e/`, `make e2e` on dev-02 | plan, apply, check, plan shows no change, retire, destroy on the testbed |
