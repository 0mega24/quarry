# The guest side of a quarry VM: a qcow2 UEFI seed image that takes its name, addresses and root's
# SSH keys from Proxmox cloud-init, with the QEMU guest agent and a serial console.
#
# An ext4 root comes from make-disk-image (nixpkgs disk-image.nix). It cannot make xfs or btrfs in a
# partition table, so those come from the repart image builder (spec/decisions/0005).
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  cfg = config.quarry.vm;
  btrfs = cfg.rootFsType == "btrfs";
  efiArch = pkgs.stdenv.hostPlatform.efiArch;
  inherit (config.system.boot.loader) ukiFile;
  # Where a path of the running system is in the root file system: on btrfs, in its subvolume.
  # The store is in the /nix subvolume, or in the root one when there is none.
  inImage =
    path:
    if !btrfs then
      path
    else if lib.hasPrefix "/nix/" path && cfg.btrfsSubvolumes ? "/nix" then
      "/${cfg.btrfsSubvolumes."/nix"}${lib.removePrefix "/nix" path}"
    else
      "/${cfg.btrfsSubvolumes."/"}${path}";
  registration = pkgs.closureInfo { rootPaths = [ config.system.build.toplevel ]; };
in
{
  imports = [
    "${modulesPath}/profiles/qemu-guest.nix"
    "${modulesPath}/virtualisation/disk-image.nix"
    "${modulesPath}/image/repart.nix"
  ];

  options.quarry.vm = {
    rootFsType = lib.mkOption {
      type = lib.types.enum [
        "ext4"
        "xfs"
        "btrfs"
      ];
      default = "ext4";
      description = "File system of the VM's root. It grows to the VM disk size at boot.";
    };
    btrfsSubvolumes = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        "/" = "@";
        "/nix" = "@nix";
        "/home" = "@home";
      };
      description = ''
        For a btrfs root: the subvolumes, by mount point. Each is mounted with compress=zstd and
        noatime. "/" must be one of them.
      '';
    };
  };

  config = lib.mkMerge [
    {
      image.format = "qcow2";
      boot.kernelParams = [ "console=ttyS0" ];
      # The LTS kernel (nixpkgs' default, built and tested by Hydra); a host can still choose another.
      boot.kernelPackages = lib.mkDefault pkgs.linuxPackages;

      services = {
        qemuGuest.enable = true;
        cloud-init = {
          enable = true;
          network.enable = true;
          # Immutable users (srvos, userborn) leave /etc/passwd read-only, and Proxmox's user-data names
          # root as the default user: users-groups would fail on `passwd -l root` at every boot. Root
          # still gets the Proxmox SSH keys (cc_ssh, disable_root is false).
          # shortcut: nixpkgs' default list without users-groups; recheck it on a nixpkgs release move.
          settings.cloud_init_modules = lib.mkIf (!config.users.mutableUsers) [
            "migrator"
            "seed_random"
            "bootcmd"
            "write-files"
            "growpart"
            "resizefs"
            "update_hostname"
            "resolv_conf"
            "ca-certs"
            "rsyslog"
          ];
        };
        openssh.enable = lib.mkDefault true;
      };

      # cloud-init owns the network and the host name.
      networking = {
        useDHCP = false;
        hostName = lib.mkDefault "";
      };
    }

    (lib.mkIf (cfg.rootFsType != "ext4") {
      assertions = [
        {
          assertion = btrfs -> cfg.btrfsSubvolumes ? "/";
          message = "quarry.vm.btrfsSubvolumes must have a subvolume for \"/\".";
        }
        {
          # inImage places the store only in the / or /nix subvolume; a deeper one would hide it.
          assertion =
            !lib.any (p: p == "/nix/store" || lib.hasPrefix "/nix/store/" p) (
              lib.attrNames cfg.btrfsSubvolumes
            );
          message = "quarry.vm.btrfsSubvolumes: /nix/store must stay in the / or /nix subvolume.";
        }
      ];

      # disk-image.nix keeps the ESP, the root label, growpart and autoResize (x-systemd.growfs,
      # which grows xfs and btrfs too); only the type and the builder change.
      fileSystems = lib.mkMerge [
        { "/".fsType = lib.mkForce cfg.rootFsType; }
        (lib.mkIf btrfs (
          lib.mapAttrs (_: subvol: {
            device = "/dev/disk/by-label/nixos";
            fsType = "btrfs";
            options = [
              "subvol=${subvol}"
              "compress=zstd"
              "noatime"
            ];
          }) cfg.btrfsSubvolumes
        ))
      ];

      image = {
        extension = lib.mkForce "qcow2";
        repart = {
          enable = true;
          name = "nixos";
          partitions = {
            "10-esp" = {
              # systemd-boot as the fallback loader finds the UKI by itself. It is also at its own
              # place: a switch (deploy-rs, nixos-rebuild) runs bootctl update, which only updates an
              # installed systemd-boot, then writes the loader entries.
              contents = {
                "/EFI/BOOT/BOOT${lib.toUpper efiArch}.EFI".source =
                  "${config.systemd.package}/lib/systemd/boot/efi/systemd-boot${efiArch}.efi";
                "/EFI/systemd/systemd-boot${efiArch}.efi".source =
                  "${config.systemd.package}/lib/systemd/boot/efi/systemd-boot${efiArch}.efi";
                "/EFI/Linux/${ukiFile}".source = "${config.system.build.uki}/${ukiFile}";
              };
              repartConfig = {
                Type = "esp";
                Format = "vfat";
                Label = "ESP";
                # As make-disk-image: room for a few generations of kernels.
                SizeMinBytes = "256M";
              };
            };
            # The last partition, so growpart can grow it into the rest of the VM disk.
            "20-root" = {
              storePaths = [ config.system.build.toplevel ];
              nixStorePrefix = inImage "/nix/store";
              contents.${inImage "/nix-path-registration"}.source = "${registration}/registration";
              repartConfig = {
                Type = "root";
                Format = cfg.rootFsType;
                Label = "nixos";
                Minimize = "guess";
              }
              // lib.optionalAttrs btrfs (
                let
                  subvols = map (s: "/${s}") (lib.attrValues cfg.btrfsSubvolumes);
                in
                {
                  Subvolumes = subvols;
                  MakeDirectories =
                    subvols
                    # The mount points inside the root subvolume.
                    ++ map inImage (lib.filter (p: p != "/") (lib.attrNames cfg.btrfsSubvolumes));
                }
              );
            };
          };
        };
      };

      # repart writes the raw image; Proxmox imports the qcow2 at the same place as for ext4.
      system.build.image = lib.mkForce (
        pkgs.runCommand "nixos-${cfg.rootFsType}-disk-image" { nativeBuildInputs = [ pkgs.qemu-utils ]; } ''
          mkdir $out
          qemu-img convert -f raw -O qcow2 \
            ${config.image.repart.image}/${config.image.baseName}.raw $out/${config.image.fileName}
        ''
      );

      # The image has store paths but no Nix database: load it once at first boot, as nixpkgs
      # sd-image.nix does, so deploy-rs and nixos-rebuild see a normal store.
      systemd.services.register-nix-paths = {
        description = "Register Nix Store Paths";
        unitConfig = {
          DefaultDependencies = false;
          ConditionPathExists = "/nix-path-registration";
        };
        wantedBy = [ "sysinit.target" ];
        before = [
          "sysinit.target"
          "shutdown.target"
          "nix-daemon.socket"
          "nix-daemon.service"
        ];
        after = [ "local-fs.target" ];
        conflicts = [ "shutdown.target" ];
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          ${lib.getExe' config.nix.package.out "nix-store"} --load-db < /nix-path-registration
          touch /etc/NIXOS
          ${lib.getExe' config.nix.package.out "nix-env"} -p /nix/var/nix/profiles/system --set /run/current-system
          rm -f /nix-path-registration
        '';
      };
    })
  ];
}
