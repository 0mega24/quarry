# The end-to-end data: the testbed nodes and one guest of a test, in the states the test walks through.
{
  image,
  kind ? "lxc",
  # The test: lxc, vm or ha (a container on ZFS, replicated, under HA).
  test ? kind,
  guest ? true,
  node ? if test == "ha" then "quarry-pve-2" else "quarry-pve-1",
  dataStorage ? "e2e-${test}",
  # The data disk's slot (VM only); a change detaches the disk, so plan refuses it.
  dataSlot ? null,
  retired ? [ ],
}:
let
  # Each test has its own VMID, MAC and address, so the tests never touch each other's guest.
  n =
    {
      lxc = 1;
      vm = 2;
      ha = 3;
    }
    .${test};
  ha = test == "ha";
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
          "backup"
        ];
      };
    }
    # quarry creates this storage with the guest and removes it after the guest. It is on the
    # testbed's pool tank (testbed/up.sh).
    // (
      if guest then
        {
          "e2e-${test}" = {
            type = "zfspool";
            pool = "tank";
            content = [
              "images"
              "rootdir"
            ];
          };
        }
        # The VM test migrates onto a storage only quarry-pve-3 has.
        // (
          if test == "vm" then
            {
              e2e-vm3 = {
                type = "zfspool";
                pool = "tank";
                content = [ "images" ];
                nodes = [ "quarry-pve-3" ];
              };
            }
          else
            { }
        )
      else
        { }
    );
    # A nightly backup of the guest, with it while it exists.
    backups =
      if guest then
        {
          "e2e-${test}" = {
            storage = "local";
            guests = [ "e2e-${test}-01" ];
            keep.last = 2;
          };
        }
      else
        { };
    guests =
      if !guest then
        { }
      else
        {
          "e2e-${test}-01" = {
            inherit kind;
            inherit node;
            vmid = 200 + n;
            memoryMiB = 1024;
            rootfs = {
              # Replication needs every disk on ZFS.
              storage = if ha then "e2e-ha" else "local";
              sizeGiB = 8;
            };
            mounts."/srv/data" = {
              storage = dataStorage;
              sizeGiB = 1;
              slot = dataSlot;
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
          }
          // (
            if ha then
              {
                replicateTo = [ "quarry-pve-3" ];
                replicationSchedule = "*/1";
                ha.nodes = {
                  quarry-pve-2 = 2;
                  quarry-pve-3 = 1;
                };
              }
            else
              { }
          );
        };
  };
}
