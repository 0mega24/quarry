# Your first guests

This makes one NixOS container and one NixOS VM, each with a data disk, from an empty folder. It is
the walkthrough template that ships with quarry (`examples/walkthrough`).

## What you need

- A Proxmox VE 9 cluster, or one node, with a directory storage that allows `images`, `rootdir`,
  `vztmpl` and `import` content (the built-in `local` storage, with those content types turned on).
- An API token for a user with the rights to create guests and upload to that storage.
- Nix with flakes on the machine you work from.

The template's dev shell brings the `quarry` command. To add quarry to a repo you have already,
see [Install](install.md).

## 1. Start from the template

```sh
mkdir web && cd web
nix flake init -t github:0mega24/quarry#walkthrough
cp ~/.ssh/id_ed25519.pub keys/deploy.pub
```

You now have four files:

| File | What it is |
|---|---|
| `flake.nix` | The inputs, the two NixOS systems, `packages.proxmox` for quarry, `deploy.nodes` for deploy-rs |
| `cluster.nix` | The box: node, storage, and the two guests as data |
| `web-01.nix` | The inside of the container (ordinary NixOS) |
| `vm-01.nix` | The inside of the VM (ordinary NixOS) |

## 2. Say where your cluster is

Edit `cluster.nix`: the node name, the storage, the bridge, the addresses. The container looks like
this:

```nix
guests.web-01 = {
  kind = "lxc";
  node = "quarry-pve-1";
  vmid = 301;
  cores = 1;
  memoryMiB = 1024;
  rootfs = { storage = "local"; sizeGiB = 8; };
  mounts."/srv/data" = { storage = "local"; sizeGiB = 2; };
  nics = [ {
    bridge = "vmbr1";
    mac = "02:00:00:00:03:01";
    ip = "10.99.0.30/24";
    gateway = "10.99.0.1";
  } ];
  sshKeys = [ (builtins.readFile ./keys/deploy.pub) ];
  tags = [ "walkthrough" ];
};
```

The VM is the same with `kind = "vm"`. `flake.nix` joins each guest to its NixOS config with one
line: `quarry.guests.web-01.image = quarry.lib.seedImage web-01;`.

## 3. Plan

```sh
nix develop
export PROXMOX_VE_ENDPOINT=https://<node>:8006/
export PROXMOX_VE_API_TOKEN='user@pve!token=secret'
export PROXMOX_VE_INSECURE=true     # only for a self-signed certificate
quarry plan .#proxmox
```

The first plan builds both seed images (the VM image is about 2.4 GB) and can take a few minutes.
It ends with `Plan: 4 to add` (two seed files, two guests) and exit code 2: a plan was saved. Read
it. Nothing has happened on the cluster yet.

## 4. Apply

```sh
quarry apply
```

quarry uploads the two images, creates the guests and starts them. The VM waits until its guest
agent answers, so `apply` returns when the VM has booted (about a minute and a half in the
[traced run](deploy-trace.md)).

## 5. Look, then plan again

```sh
ssh -J quarry@10.77.0.31 root@10.99.0.30 'systemctl is-system-running; findmnt /srv/data'
quarry plan .#proxmox     # No changes. Exit 0.
```

## 6. Change the inside

Edit `vm-01.nix` (change the page nginx serves, say), then:

```sh
deploy .#vm-01
quarry plan .#proxmox     # still No changes: the inside is not quarry's
```

## 7. Clean up

Remove both guests from `cluster.nix`, add their names to `quarry.retired`, then plan and apply:

```nix
quarry.retired = [ "web-01" "vm-01" ];
```

Without the `retired` line, `quarry plan` refuses to destroy them.
