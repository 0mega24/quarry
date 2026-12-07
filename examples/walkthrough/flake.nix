{
  description = "quarry walkthrough: a NixOS container and a NixOS VM, made by quarry, updated by deploy-rs";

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

      # What runs inside each guest. quarry seeds the guest with it; deploy-rs updates it later.
      web-01 = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          "${nixpkgs}/nixos/modules/virtualisation/proxmox-lxc.nix"
          ./web-01.nix
        ];
      };
      vm-01 = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          quarry.nixosModules.proxmox-vm
          ./vm-01.nix
        ];
      };

      # deploy-rs target. The guest network is NAT-only, so SSH goes through the node.
      deployNode = nixos: address: {
        hostname = address;
        sshUser = "root";
        sshOpts = [
          "-J"
          "quarry@10.77.0.31"
          "-o"
          "StrictHostKeyChecking=accept-new"
        ];
        profiles.system.path = deploy-rs.lib.${system}.activate.nixos nixos;
      };
    in
    {
      nixosConfigurations = { inherit web-01 vm-01; };

      # The Proxmox side: `quarry plan .#proxmox` builds this (and the seed images) and plans it.
      packages.${system}.proxmox = quarry.lib.config {
        inherit pkgs;
        modules = [
          ./cluster.nix
          {
            quarry.guests.web-01.image = quarry.lib.seedImage web-01;
            quarry.guests.vm-01.image = quarry.lib.seedImage vm-01;
          }
        ];
      };

      # The inside: `deploy .#web-01` pushes the NixOS config, with rollback if SSH breaks.
      deploy.nodes = {
        web-01 = deployNode web-01 "10.99.0.30";
        vm-01 = deployNode vm-01 "10.99.0.31";
      };

      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = [
          quarry.packages.${system}.quarry
          deploy-rs.packages.${system}.deploy-rs
        ];
      };
    };
}
