# quarry

Proxmox VE from Nix data, through an OpenTofu plan. You describe nodes, storage, networks, SDN,
firewall, access, backups and guests (LXC containers and VMs) as Nix options. quarry checks the
data, renders it as OpenTofu JSON for the [bpg/proxmox](https://github.com/bpg/terraform-provider-proxmox)
provider (0.123), and applies only a plan you have seen. It seeds each guest from a NixOS image
(container tarball or VM qcow2), and adopts guests that exist already.

quarry manages the box, not what runs inside it: deploy the guest's NixOS config with your usual
tool (`nixos-rebuild --target-host`, deploy-rs).

Built on [bedrock](https://github.com/0mega24/bedrock), like
[slate](https://github.com/0mega24/slate) (Cloudflare) and
[outcrop](https://github.com/0mega24/outcrop) (DigitalOcean).

## Install

```nix
{
  inputs.quarry.url = "github:0mega24/quarry";

  outputs = { nixpkgs, quarry, ... }: let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};
  in {
    # The configuration quarry plans: `quarry plan .#proxmox`.
    packages.${system}.proxmox = quarry.lib.config {
      inherit pkgs;
      modules = [ ./cluster.nix ];
    };
    # VMs: the NixOS side of a quarry VM (qcow2 seed image, cloud-init, guest agent).
    nixosConfigurations.vm-01 = nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [ quarry.nixosModules.proxmox-vm ./vm-01.nix ];
    };
  };
}
```

The CLI is `packages.<system>.quarry` (OpenTofu with the provider is on its PATH). A complete
example: `nix flake init -t github:0mega24/quarry`.

## Example

```nix
{
  quarry.nodes.pve-1 = { };
  quarry.storage.local = {
    type = "dir";
    external = true; # made by Proxmox: quarry only names it
    content = [ "images" "rootdir" "vztmpl" "import" ];
  };

  quarry.guests.web-01 = {
    kind = "lxc";
    node = "pve-1";
    vmid = 301;
    cores = 1;
    memoryMiB = 1024;
    rootfs = { storage = "local"; sizeGiB = 8; };
    nics = [ { bridge = "vmbr0"; ip = "192.0.2.21/24"; gateway = "192.0.2.1"; } ];
    image = quarry.lib.seedImage self.nixosConfigurations.web-01;
  };
}
```

An existing guest: `quarry adopt <node>/<vmid> [name]` prints its data with
`origin = "adopted"`; the first plan for it shows no change.

A rename: give the guest its new name and `renamedFrom = "<old name>"`. quarry moves the guest and
each object named after it in the state, so the plan updates them in place (the Proxmox name, a
container's hostname), and `quarry plan` refuses a plan that would destroy or replace any of them.
Remove `renamedFrom` once a plan with it shows no change.

## Commands

| Command | What it does |
|---|---|
| `quarry plan .#proxmox` | Builds the configuration, plans, and saves the plan (exit 2: changes) |
| `quarry apply` | Applies the saved plan only; refuses when the configuration changed |
| `quarry move` | Makes the moves the last plan found (volumes, VM storage migrations) |
| `quarry adopt NODE/VMID [NAME]` | Prints the data of a live guest as a Nix file |
| `quarry state save FILE` / `restore FILE` | The state, encrypted with sops (sops from your PATH) |
| `quarry state list\|show\|rm\|mv` | OpenTofu state commands in the work folder |

The work folder (plan, state) is `${XDG_STATE_HOME:-$HOME/.local/state}/quarry`, or `$QUARRY_DIR`.

## Raw layer

Every resource and data source of the provider works without a quarry option:

```nix
quarry.resources.proxmox_virtual_environment_dns.pve-1 = { node_name = "pve-1"; domain = "example.com"; servers = [ "192.0.2.53" ]; };
quarry.data.proxmox_virtual_environment_version.this = { };
quarry.imports = [ { to = "proxmox_virtual_environment_dns.pve-1"; id = "pve-1"; } ];
```

A raw object with the same type and name as a typed one is an error.

## Checks

The token decides what quarry may change. The checks stop only what the API would refuse, so the
error comes at evaluation and not halfway through an apply. Each error names the object, for
example:

- a node, storage, pool, group, ipset, vnet or SDN zone that the data does not have;
- storage that is not on the guest's node, or that does not allow the content;
- VM-only options (disk bus, cpuType, guestAgent, rng, cloudInit, NIC queues) on a container;
- two mounts in the same slot; an ACL with both a user and a group.

One exception: a duplicate VMID, MAC address or IP between guests is an error, though the API
allows the last two. They are almost always a copy-paste mistake.

## Token

`PROXMOX_VE_ENDPOINT` and `PROXMOX_VE_API_TOKEN` (`user@realm!id=secret`), from the environment;
`PROXMOX_VE_INSECURE=true` for a self-signed certificate. quarry reads no token from disk.
`quarry adopt` and `quarry move` also use SSH to the node.

## Develop

| Command | What it does |
|---|---|
| `make check` | The merge gate: format, lint, tests, build |
| `make test` | Go tests, fixtures, golden files, `tofu validate`; no cluster |
| `make test e2e` / `make test ha` | End to end on a test cluster (see `tests/e2e`) |
| `make fmt` / `make check format` | Format / check the format |

## License

Apache-2.0. Copyright 2026 Sean Lidy (0mega24/omega24). See [LICENSE](LICENSE).
