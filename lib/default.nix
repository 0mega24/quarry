# quarry's library: evaluate the data, check it, turn it into OpenTofu JSON. bedrock's mkTool adds
# the raw layer, `plan` and `config`.
{ bedrock, lib }:
bedrock.lib.mkTool {
  name = "quarry";
  schema = ./schema.nix;
  checks = import ./checks.nix { inherit lib; };
  render = import ./tofu.nix { inherit lib; };
}
// {
  # The seed image file of a NixOS system: the proxmox-lxc tarball or the proxmox-vm qcow2.
  seedImage = nixos: "${nixos.config.system.build.image}/${nixos.config.image.filePath}";
}
