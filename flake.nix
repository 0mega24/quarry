{
  description = "quarry: Proxmox guests from Nix data, through an OpenTofu plan";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  };

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = [
          pkgs.opentofu
          pkgs.nixfmt
          pkgs.statix
          pkgs.deadnix
          pkgs.jq
        ];
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
