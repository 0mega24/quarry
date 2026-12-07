# The end-to-end data: the testbed nodes and one guest of a kind, in the states the test walks through.
{
  image,
  kind ? "lxc",
  guest ? true,
  node ? "quarry-pve-1",
  dataStorage ? "e2e-${kind}",
  retired ? [ ],
}:
let
  # Each kind has its own VMID, MAC and address, so the two tests never touch each other's guest.
  n = if kind == "lxc" then 1 else 2;
in
{
  quarry = {
    inherit retired;
    nodes = {
      quarry-pve-1 = { };
      quarry-pve-2 = { };
      quarry-pve-3 = { };
    };
    storage = {
      local = {
        type = "dir";
        external = true;
        content = [
          "images"
          "rootdir"
          "vztmpl"
          "import"
        ];
      };
    }
    # quarry creates this storage with the guest and removes it after the guest. It is on the
    # testbed's pool tank (testbed/up.sh).
    // (
      if guest then
        {
          "e2e-${kind}" = {
            type = "zfspool";
            pool = "tank";
            content = [
              "images"
              "rootdir"
            ];
          };
        }
      else
        { }
    );
    guests =
      if !guest then
        { }
      else
        {
          "e2e-${kind}-01" = {
            inherit kind;
            inherit node;
            vmid = 200 + n;
            memoryMiB = 1024;
            rootfs = {
              storage = "local";
              sizeGiB = 8;
            };
            mounts."/srv/data" = {
              storage = dataStorage;
              sizeGiB = 1;
            };
            nics = [
              {
                bridge = "vmbr1";
                mac = "02:00:00:00:02:0${toString n}";
                ip = "10.99.0.2${toString n}/24";
                gateway = "10.99.0.1";
              }
            ];
            inherit image;
            # A throwaway key (its private half was deleted). The newline is what readFile gives.
            sshKeys = [
              "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILJRdg2JawbTzonKgqkZbWJ1/x/f7q99e0zeezABed7X quarry-e2e\n"
            ];
            tags = [ "quarry-e2e" ];
          };
        };
  };
}
