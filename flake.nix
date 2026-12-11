{
  description = "quarry: Proxmox guests from Nix data, through an OpenTofu plan";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # The branch until bedrock is merged; then main.
    bedrock = {
      url = "github:0mega24/bedrock/bedrock";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      bedrock,
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      # OpenTofu with the bpg provider from nixpkgs: no registry download at init.
      tofu = pkgs.opentofu.withPlugins (p: [ p.bpg_proxmox ]);
      # The seed image of a quarry VM with the given root file system type.
      vmImage =
        rootFsType:
        (nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            ./modules/proxmox-vm.nix
            {
              system.stateVersion = "26.11";
              quarry.vm = { inherit rootFsType; };
            }
          ];
        }).config.system.build.image;
    in
    {
      lib = import ./lib {
        inherit bedrock;
        inherit (nixpkgs) lib;
      };
      nixosModules.proxmox-vm = ./modules/proxmox-vm.nix;

      templates = {
        walkthrough = {
          path = ./examples/walkthrough;
          description = "One NixOS container with a data volume, made by quarry, updated by deploy-rs";
        };
        default = self.templates.walkthrough;
      };

      packages.${system} = {
        # The CLI. OpenTofu with the bpg/proxmox provider is on its PATH; nix is the user's own.
        quarry = pkgs.buildGoModule {
          pname = "quarry";
          version = "0.2.0";
          src = nixpkgs.lib.fileset.toSource {
            root = ./.;
            fileset = nixpkgs.lib.fileset.unions [
              ./go.mod
              ./go.sum
              ./cmd
              ./internal
            ];
          };
          vendorHash = "sha256-7K17JaXFsjf163g5PXCb5ng2gYdotnZ2IDKk8KFjNj0=";
          subPackages = [ "cmd/quarry" ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postInstall = "wrapProgram $out/bin/quarry --prefix PATH : ${nixpkgs.lib.makeBinPath [ tofu ]}";
          meta.mainProgram = "quarry";
        };
        default = self.packages.${system}.quarry;

        # The docs site (Starlight): `nix build .#docs`, then open result/index.html.
        docs = import ./site {
          inherit pkgs;
          inherit (nixpkgs) lib;
        };

        # The guest image the end-to-end test deploys.
        e2e-lxc-image =
          (nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [ ./tests/e2e/guest.nix ];
          }).config.system.build.tarball;
        e2e-vm-image = vmImage "ext4";
        e2e-vm-image-xfs = vmImage "xfs";
        e2e-vm-image-btrfs = vmImage "btrfs";
        e2e-disks-image =
          (nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [ ./tests/e2e/disks-guest.nix ];
          }).config.system.build.image;
      };

      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = [
          tofu
          pkgs.nixfmt
          pkgs.statix
          pkgs.deadnix
          pkgs.jq
          pkgs.go
          pkgs.nodejs
        ];
        # No C compiler here: with cgo on, Go links test binaries against a glibc the shell does
        # not bring, which a machine may not have.
        env.CGO_ENABLED = "0";
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
