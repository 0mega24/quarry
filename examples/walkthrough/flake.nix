{
  description = "quarry walkthrough: a NixOS container with a data volume, made by quarry, updated by deploy-rs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    quarry = {
      url = "git+https://github.com/0mega24/quarry";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      quarry,
      deploy-rs,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      # What runs inside the guest. quarry seeds the guest with it; deploy-rs updates it later.
      web-01 = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [ ./web-01.nix ];
      };
    in
    {
      nixosConfigurations.web-01 = web-01;

      # The Proxmox side: `quarry plan .#proxmox` builds this (and the seed image) and plans it.
      packages.${system}.proxmox = quarry.lib.config {
        inherit pkgs;
        modules = [
          ./cluster.nix
          {
            quarry.guests.web-01.image = "${web-01.config.system.build.image}/${web-01.config.image.filePath}";
          }
        ];
      };

      # The inside: `deploy .#web-01` pushes the NixOS config, with rollback if SSH breaks.
      deploy.nodes.web-01 = {
        hostname = "10.99.0.30";
        sshUser = "root";
        # The guest network is NAT-only; reach it through the node.
        sshOpts = [
          "-J"
          "quarry@10.77.0.31"
          "-o"
          "StrictHostKeyChecking=accept-new"
        ];
        profiles.system.path = deploy-rs.lib.${system}.activate.nixos web-01;
      };

      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = [
          quarry.packages.${system}.quarry
          deploy-rs.packages.${system}.deploy-rs
        ];
      };
    };
}
