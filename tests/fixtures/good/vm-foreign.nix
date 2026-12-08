# A non-NixOS cloud image (no guest agent, keys for the image's own user) and a VM with the host
# CPU type for nested KVM.
{
  quarry = {
    nodes.pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "import"
      ];
    };
    guests = {
      debian-01 = {
        kind = "vm";
        node = "pve-1";
        vmid = 231;
        rootfs = {
          storage = "local";
          sizeGiB = 4;
        };
        nics = [
          {
            bridge = "vmbr1";
            mac = "02:00:00:00:02:31";
            ip = "10.99.0.61/24";
            gateway = "10.99.0.1";
          }
        ];
        image = "/nix/store/00000000000000000000000000000000-debian-13-genericcloud-amd64.qcow2";
        guestAgent = false;
        cloudInitUser = "debian";
        sshKeys = [ "ssh-ed25519 AAAAexample test" ];
      };
      nested-01 = {
        kind = "vm";
        node = "pve-1";
        vmid = 232;
        rootfs = {
          storage = "local";
          sizeGiB = 8;
        };
        image = "/nix/store/00000000000000000000000000000000-nixos-disk-image/nixos.qcow2";
        cpuType = "host";
      };
    };
  };
}
