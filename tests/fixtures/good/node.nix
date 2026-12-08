# Node settings: DNS, time zone, the whole /etc/hosts, and standard apt repositories on or off.
{
  quarry.nodes.pve-1 = {
    dns = {
      domain = "lab.example";
      servers = [ "10.0.0.1" ];
    };
    timeZone = "Europe/Berlin";
    hosts = {
      "127.0.0.1" = [ "localhost" ];
      "10.0.0.11" = [
        "pve-1.lab.example"
        "pve-1"
      ];
    };
    apt = {
      no-subscription = true;
      enterprise = false;
    };
  };
}
