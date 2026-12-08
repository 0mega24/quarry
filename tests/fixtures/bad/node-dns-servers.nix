# expect: node pve-1: at most 3 dns servers
{
  quarry.nodes.pve-1.dns = {
    domain = "lab.example";
    servers = [
      "10.0.0.1"
      "10.0.0.2"
      "10.0.0.3"
      "10.0.0.4"
    ];
  };
}
