# quarry

Proxmox guests from Nix data. Each guest is described by a small data file (node, VMID, cores,
memory, disks, network, mounts), next to the cluster's storage, networks, firewall, access and
backups. quarry checks the data, turns it into an OpenTofu configuration for the bpg/proxmox
provider, and shows a plan before any change. It seeds each guest from a NixOS image (container
tarball or VM qcow2) and creates, moves, resizes and retires guests. It also adopts guests that
exist already (`origin = "adopted"`, `quarry adopt`), also VMs made without cloud-init.

It does not configure what runs inside a guest. That is the NixOS config of the guest, deployed
by deploy-rs from the consumer repo (0mega24/nixos).

Docs: `make docs`, then open `result/index.html`; the sources are in `docs/`. Tasks: `bd ready`.

## Layout

```
quarry/
├── flake.nix          # lib, nixosModules.proxmox-vm, packages.quarry, templates
├── lib/               # Nix: data -> checks -> OpenTofu JSON
│   ├── default.nix    #   bedrock.lib.mkTool (evaluate, plan, config, raw layer) and seedImage
│   ├── schema.nix     #   the options (nodes, guests, retired); errors name the field
│   ├── checks.nix     #   rules across guests (duplicate VMID, MAC, IP; unknown node)
│   └── tofu.nix       #   guests -> bpg/proxmox resources
├── modules/           # NixOS side of a VM: qcow2 seed image, cloud-init, guest agent
├── cmd/quarry/        # the CLI (Go): bedrock's plan, apply and state, and quarry move, adopt
├── internal/plan/     # quarry's hooks for bedrock's core: its guards, adoption and move checks
├── examples/          # the walkthrough flake template
├── testbed/           # the nested Proxmox cluster on vector
├── tests/             # fixtures + golden JSON (make test), e2e on the testbed (make e2e)
├── site/              # the docs site (Starlight); sync.mjs copies docs/ into it
└── docs/, spec/       # design, known issues, decisions
```

## How a consumer repo uses it

```nix
inputs.quarry.url = "github:0mega24/quarry";
packages.x86_64-linux.proxmox = quarry.lib.config {
  inherit pkgs;
  modules = [ ./cluster.nix { quarry.guests.web-01.image = quarry.lib.seedImage web-01; } ];
};
```

Then `quarry plan .#proxmox` and `quarry apply`. The work folder (the plan, the state)
is `${XDG_STATE_HOME:-$HOME/.local/state}/quarry`, or `$QUARRY_DIR`. The walkthrough template has a whole example:
`nix flake init -t github:0mega24/quarry`.
