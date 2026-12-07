# quarry walkthrough

A NixOS container (`web-01`) and a NixOS VM (`vm-01`), each with a data volume. quarry makes the
Proxmox side from Nix data and seeds each guest with its NixOS config; deploy-rs updates that config
later without quarry.

| File | What it is |
|---|---|
| `flake.nix` | Inputs, the two NixOS systems, `packages.proxmox` for quarry, `deploy.nodes` for deploy-rs |
| `cluster.nix` | The Proxmox side as data: node, VMID, CPU, memory, disks, network, keys |
| `web-01.nix`, `vm-01.nix` | What runs inside each guest |
| `keys/deploy.pub` | Your deploy key |

1. `nix flake init -t git+https://github.com/0mega24/quarry#walkthrough`
2. Put your deploy key in `keys/deploy.pub`. Set the node, storage and network in `cluster.nix`.
   The VM image is uploaded as `import` content: the storage in `imageStorage` (default `local`)
   must allow it.
3. `nix develop`, then set `PROXMOX_VE_ENDPOINT`, `PROXMOX_VE_API_TOKEN` (and `PROXMOX_VE_INSECURE=true`
   for a self-signed certificate).
4. `quarry plan .#proxmox` (builds the seed images, saves a plan), then `quarry apply`.
5. Change `web-01.nix` or `vm-01.nix`, then `deploy .#web-01` or `deploy .#vm-01`.
   `quarry plan .#proxmox` still shows no changes: the inside belongs to deploy-rs.
