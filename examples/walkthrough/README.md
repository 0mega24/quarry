# quarry walkthrough

One NixOS container with a data volume: quarry makes the Proxmox box from Nix data, the box is
seeded with the NixOS config, and deploy-rs updates that config later without quarry.

1. `nix flake init -t git+https://github.com/0mega24/quarry#walkthrough`
2. Put your deploy key in `keys/deploy.pub`. Set the node, storage and network in `cluster.nix`.
3. `nix develop`, then set `PROXMOX_VE_ENDPOINT`, `PROXMOX_VE_API_TOKEN` (and `PROXMOX_VE_INSECURE=true`
   for a self-signed certificate).
4. `quarry plan .#proxmox` (builds the seed image, saves a plan), then `quarry apply`.
5. Change `web-01.nix`, then `deploy .#web-01`. `quarry plan .#proxmox` still shows no changes:
   the inside belongs to deploy-rs.
