# Users, groups and permissions

Give people access to the cluster or to some guests: users, groups, roles, ACLs and pools.

## Before you start

- The realm of each user: `@pve` for Proxmox's own users, `@pam` for the node's Linux users.
- Passwords and API tokens are not in the data. Both are secrets, and anything in the data ends up
  in the Nix store and the OpenTofu state. They wait for the secrets design (decision 0004). Set
  them in Proxmox.

## 1. Write the access data

```nix
quarry.access = {
  roles.VMWatcher = [ "VM.Audit" "VM.Console" ];
  groups.ops.comment = "operators";
  users."alice@pve" = { groups = [ "ops" ]; email = "alice@example.org"; };
  acls = [
    { path = "/pool/web"; role = "VMWatcher"; group = "ops"; }
    { path = "/"; role = "PVEAuditor"; user = "alice@pve"; propagate = false; }
  ];
  pools.web.comment = "web guests";
};
quarry.guests.web-01.pool = "web";
```

- A user ID has a realm (`alice@pve`).
- An ACL gives one role to one user or one group on one path. The role is a built-in one
  (`PVEAuditor`, `PVEVMAdmin`, ...) or one from `roles`.
- A pool groups guests, so that one ACL on `/pool/<name>` covers all of them.

## 2. Plan and apply

```sh
quarry plan .#proxmox
quarry apply
```

## Check it worked

On a node:

```sh
pveum user list
pveum acl list
```

The users, their groups and the ACLs are there. `quarry plan .#proxmox` shows no changes.
