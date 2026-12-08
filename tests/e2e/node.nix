# The node settings end-to-end data: DNS, time zone, /etc/hosts and an apt repository on
# quarry-pve-3, changed or as the testbed has them, in the states tests/e2e/node.sh walks through.
{
  settings ? true,
  changed ? false,
}:
{
  quarry.nodes.quarry-pve-3 =
    if settings then
      {
        dns = {
          domain = "lab.omega24.dev";
          servers = [ "10.77.0.1" ] ++ (if changed then [ "9.9.9.9" ] else [ ]);
        };
        timeZone = if changed then "Europe/Berlin" else "Etc/UTC";
        hosts = {
          "127.0.0.1" = [ "localhost" ];
          "::1" = [
            "localhost"
            "ip6-localhost"
            "ip6-loopback"
          ];
          "ff02::1" = [ "ip6-allnodes" ];
          "ff02::2" = [ "ip6-allrouters" ];
          "10.77.0.33" = [
            "quarry-pve-3.lab.omega24.dev"
            "quarry-pve-3"
          ];
        }
        // (if changed then { "10.99.0.250" = [ "e2e-node" ]; } else { });
        apt.no-subscription = !changed;
      }
    else
      { };
}
