# Users, groups and permissions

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

- A user ID has a realm: `@pve` for Proxmox's own users, `@pam` for the node's Linux users.
- An ACL gives one role to one user or one group on one path. The role is a built-in one
  (`PVEAuditor`, `PVEVMAdmin`, ...) or one from `roles`.
- A pool groups guests, so that one ACL on `/pool/<name>` covers all of them.

Passwords and API tokens are not in the data. Both are secrets, and anything in the data ends up in
the Nix store and the OpenTofu state. They wait for the secrets design (decision 0004).
