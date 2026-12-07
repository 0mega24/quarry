# quarry

Proxmox guests from Nix data. Each guest is described by a small data file (node, VMID, cores,
memory, disk, NIC, mounts). quarry checks the data, turns it into an OpenTofu configuration for the
bpg/proxmox provider (through terranix), and shows a plan before any change. It builds guest
images from nixpkgs (`proxmox-lxc`, `proxmox`) and creates, resizes and retires guests.

It does not configure what runs inside a guest. That is the NixOS config of the guest, deployed
by deploy-rs from the consumer repo (0mega24/nixos).

Status: skeleton. Tasks: `bd ready`.

## Planned layout

```
quarry/
├── flake.nix          # lib.plan, packages.quarry, checks
├── schema/            # the guest data shape as NixOS-style option types; errors name the field
├── lib/               # data -> terranix -> OpenTofu JSON; import blocks for adoption
├── cli/               # quarry plan | apply | adopt | retire (a thin wrapper over tofu)
├── tests/fixtures/    # sample guest files; every rule has a passing and a failing fixture
└── docs/              # how a consumer repo uses quarry
```

## How a consumer repo uses it

```nix
inputs.quarry.url = "github:0mega24/quarry";
# make pve-plan in the consumer:
quarry.lib.plan { guests = { gatus-01 = import ./hosts/gatus-01/proxmox.nix; }; }
```
