# 0001: Scope, boundary and safety rules

Date: 2026-12-07. Status: accepted. Origin: 0mega24/nixos decision 0007.

## Decision
quarry owns the guest box on Proxmox (create, resize, retire) and the guest image upload. It does
not own what runs inside a guest. Input: an attribute set of guest data files. Output: OpenTofu
JSON and a plan. Tools: terranix, OpenTofu, the bpg/proxmox provider, nixpkgs image builders.

Safety: plan before apply; adopt existing guests with import blocks until the plan is empty;
`prevent_destroy` on every guest; start with a read-only API token. Where state lives and how it
is encrypted is decision 0002 (open).

## Consequences
It replaces `nixmox.zsh create` and `template`. Until a guest is adopted, nixmox stays its owner.
