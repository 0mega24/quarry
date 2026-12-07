# quarry

Proxmox guests from Nix data. Each guest is described by a small data file (node, VMID, cores,
memory, disk, NIC, mounts). quarry checks the data, turns it into an OpenTofu configuration for the
bpg/proxmox provider (through terranix), and shows a plan before any change. It builds guest
images from nixpkgs (`proxmox-lxc`, `proxmox`) and creates, resizes and retires guests.

It does not configure what runs inside a guest. That is the NixOS config of the guest, deployed
by deploy-rs from the consumer repo (0mega24/nixos).

Status: skeleton. Tasks: `bd ready`.

## Layout

```
quarry/
├── flake.nix          # lib, nixosModules.proxmox-vm, packages.quarry, templates
├── lib/               # Nix: data -> checks -> OpenTofu JSON
│   ├── default.nix    #   evaluate, plan, config, seedImage
│   ├── schema.nix     #   the options (nodes, guests, retired); errors name the field
│   ├── checks.nix     #   rules across guests (duplicate VMID, MAC, IP; unknown node)
│   └── tofu.nix       #   guests -> bpg/proxmox resources
├── modules/           # NixOS side of a VM: qcow2 seed image, cloud-init, guest agent
├── cmd/quarry/        # the CLI (Go, cobra): quarry plan | apply
├── internal/plan/     # nix build, OpenTofu, and the guards
├── examples/          # the walkthrough flake template
├── testbed/           # the nested Proxmox cluster on vector
├── tests/             # fixtures + golden JSON (make test), e2e on the testbed (make e2e)
└── docs/, spec/       # design, known issues, decisions
```

## How a consumer repo uses it

```nix
inputs.quarry.url = "github:0mega24/quarry";
# make pve-plan in the consumer:
quarry.lib.plan { guests = { gatus-01 = import ./hosts/gatus-01/proxmox.nix; }; }
```
