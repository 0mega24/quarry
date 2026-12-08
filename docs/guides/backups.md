# Backups

A backup job is a schedule, a storage, and the guests it covers.

```nix
quarry.backups = {
  nightly = {
    storage = "local";
    schedule = "02:30";
    guests = [ "web-01" ];
    keep = { last = 3; daily = 7; weekly = 4; };
  };
  weekly = { storage = "local"; schedule = "sun 04:00"; all = true; mode = "stop"; };
};
```

- The storage must allow `backup` content.
- `schedule` uses the Proxmox calendar format (`02:30`, `sun 04:00`, `*/6:00`).
- `mode`: `snapshot` (the default, no downtime), `suspend`, or `stop` (the guest is shut down for
  the backup: the most consistent copy).
- Each mount has `backup = true` by default. Set it to `false` for a disk with data you can make
  again (a cache, a build folder).

Backups are the one copy of the inside. quarry can make a guest again from data, and deploy-rs can
put the NixOS config back, but the files in `/srv/data` come only from a backup.
