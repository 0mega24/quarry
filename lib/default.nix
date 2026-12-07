# quarry's library: evaluate the data, check it, turn it into OpenTofu JSON.
{ lib }:
let
  evaluate =
    modules:
    let
      cfg = (lib.evalModules { modules = [ ./schema.nix ] ++ modules; }).config.quarry;
    in
    {
      errors = import ./checks.nix { inherit lib; } cfg;
      tofu = import ./tofu.nix { inherit lib; } cfg;
    };
  # The OpenTofu configuration, or an error that lists every problem in the data.
  plan =
    modules:
    let
      result = evaluate modules;
    in
    if result.errors == [ ] then
      result.tofu
    else
      throw "quarry: the data has errors:\n${lib.concatMapStrings (e: "  - ${e}\n") result.errors}";
in
{
  inherit evaluate plan;

  # The OpenTofu configuration as a file derivation. Building it builds every guest image it
  # names, because the image paths are part of its text.
  config = { pkgs, modules }: pkgs.writeText "main.tf.json" (builtins.toJSON (plan modules));
  # The seed image file of a NixOS system: the proxmox-lxc tarball or the proxmox-vm qcow2.
  seedImage = nixos: "${nixos.config.system.build.image}/${nixos.config.image.filePath}";

}
