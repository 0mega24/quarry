# 0002: A Nix module schema, turned into OpenTofu JSON without terranix

Date: 2026-12-07. Status: accepted.

## Context
terranix maps Nix to Terraform JSON with its own module system. quarry already needs a module
system for its own schema (types, defaults, checks that name the field).

## Decision
quarry's schema is plain `lib.evalModules`. `lib/tofu.nix` builds the OpenTofu JSON as a Nix
attribute set and `builtins.toJSON` writes it. No terranix input.

## Consequences
One module system and no extra flake input. quarry writes resource blocks by hand, one function per
resource type, which is also where the field mapping is reviewed.
