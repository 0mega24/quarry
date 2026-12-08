# The end-to-end data for tests/e2e/foreign.sh: a Debian cloud image VM that Nix fetches and pins,
# and a NixOS VM with the host CPU type for nested KVM.
{
  pkgs,
  # The e2e NixOS VM image (qcow2).
  image,
  # The public key that may log in to the Debian guest.
  sshKey,
  guest ? true,
  retired ? [ ],
}:
let
  # A dated build, so the image never changes under the test. A new build: new url and hash.
  debian = pkgs.fetchurl {
    url = "https://cloud.debian.org/images/cloud/trixie/20261130-2678/debian-13-genericcloud-amd64-20261130-2678.qcow2";
    hash = "sha512-9buOhOsrmd5T84ss+q1oNkvc66zjAHI1w2dnjwO2KNGLCfwg7iFMJchabz5utM22j86ZeDN+iTnKHzXXbs+EBw==";
  };
  vm = n: {
    kind = "vm";
    node = "quarry-pve-1";
    vmid = 230 + n;
    memoryMiB = 1024;
    rootfs = {
      storage = "local";
      sizeGiB = 8;
    };
    nics = [
      {
        bridge = "vmbr1";
        mac = "02:00:00:00:02:3${toString n}";
        ip = "10.99.0.6${toString n}/24";
        gateway = "10.99.0.1";
      }
    ];
    tags = [ "quarry-e2e" ];
  };
in
{
  quarry = {
    inherit retired;
    nodes.quarry-pve-1 = { };
    storage.local = {
      type = "dir";
      external = true;
      content = [
        "images"
        "rootdir"
        "vztmpl"
        "import"
        "backup"
      ];
    };
    guests =
      if !guest then
        { }
      else
        {
          e2e-debian-01 = vm 1 // {
            image = "${debian}";
            # The Debian cloud image has no qemu-guest-agent.
            guestAgent = false;
            cloudInitUser = "debian";
            sshKeys = [ sshKey ];
          };
          e2e-nested-01 = vm 2 // {
            inherit image;
            cpuType = "host";
          };
        };
  };
}
