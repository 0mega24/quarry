{
  description = "quarry: Proxmox guests from Nix data, through an OpenTofu plan";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  };

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      # OpenTofu with the bpg provider from nixpkgs: no registry download at init.
      tofu = pkgs.opentofu.withPlugins (p: [ p.bpg_proxmox ]);
    in
    {
      lib = import ./lib { inherit (nixpkgs) lib; };
      nixosModules.proxmox-vm = ./modules/proxmox-vm.nix;

      templates = {
        walkthrough = {
          path = ./examples/walkthrough;
          description = "One NixOS container with a data volume, made by quarry, updated by deploy-rs";
        };
        default = self.templates.walkthrough;
      };

      packages.${system} = {
        quarry = pkgs.writeShellApplication {
          name = "quarry";
          runtimeInputs = [
            tofu
            pkgs.jq
            pkgs.curl
          ];
          text = builtins.readFile ./cli/quarry.sh;
        };
        default = self.packages.${system}.quarry;

        # The guest image the end-to-end test deploys.
        e2e-lxc-image =
          (nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [ ./tests/e2e/guest.nix ];
          }).config.system.build.tarball;
        e2e-vm-image =
          (nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [
              ./modules/proxmox-vm.nix
              { system.stateVersion = "26.11"; }
            ];
          }).config.system.build.image;
      };

      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = [
          tofu
          pkgs.nixfmt
          pkgs.statix
          pkgs.deadnix
          pkgs.jq
        ];
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
