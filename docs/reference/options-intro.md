# Options

Every option of the quarry data, generated from `lib/schema.nix` when this site is built, so it is
always the options of this version. Each entry gives the type, the default and what the option does.

Rules that span several options (a storage must be on the guest's node, two guests may not share a
VMID, and so on) are in [Checks and guards](checks.md).
