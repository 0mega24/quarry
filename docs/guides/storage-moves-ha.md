# Storage, moves and HA

Declare storage, move a guest to another node or storage, and keep a guest running when its node
fails.

## Before you start

- For a move: the target node is in `quarry.nodes` and the target storage is on it.
- For HA: a ZFS pool with the same name on both nodes.

## 1. Declare the storage

Every storage a guest names is in `quarry.storage`. A storage that Proxmox already has (the
built-in `local`, say) is `external = true`: quarry only checks it. Any other storage quarry makes
before the guests that use it.

```nix
quarry.storage = {
  local = { type = "dir"; external = true; content = [ "vztmpl" "import" ]; };
  tank = { type = "zfspool"; pool = "tank"; content = [ "images" "rootdir" ]; };
  share = {
    type = "nfs";
    server = "10.0.0.5";
    export = "/srv/proxmox";
    content = [ "images" ];
    nodes = [ "pve-1" ];           # leave out for every node
  };
};
```

`content` says what may go on it: `rootdir` (container disks), `images` (VM disks), `vztmpl`
(container seed images), `import` (VM seed images), `backup`.

## 2. Move a guest

Change the data, then plan. quarry finds the kind of move:

| You change | What happens |
|---|---|
| `node` | The guest migrates. A running container restarts on the new node; a VM migrates live. |
| A VM disk's `storage` | The disk moves while the VM runs. |
| A container volume's `storage` | `quarry plan` stops and lists the move. `quarry move` shuts the container down, moves the volume, and starts it again. |
| A VM's `node` and a disk's `storage` at once | `quarry plan` stops and lists it. `quarry move` migrates the VM live, with the new storage. |

```sh
quarry plan .#proxmox
quarry move               # only when the plan lists moves; then plan again
quarry apply              # when the plan has other changes
```

## 3. Replicate and put under HA

For a guest that must survive the loss of its node, put every disk on a ZFS pool that both nodes
have, replicate it, and put it under HA:

```nix
guests.db = {
  node = "pve-1";
  rootfs = { storage = "tank"; sizeGiB = 8; };
  replicateTo = [ "pve-2" ];                   # a copy every 15 minutes
  ha.nodes = { pve-1 = 2; pve-2 = 1; };        # prefer pve-1
  # ...
};
```

From then on Proxmox decides where the guest runs. `node` is only where it is created; after a
failover, quarry plans no change. A failover can lose the writes since the last replication.

## Check it worked

- After a move: `quarry plan .#proxmox` shows no change for the moved guest.
- Replication and HA, on a node: `pvesr status` lists the replication jobs and `ha-manager status`
  lists the guest.
