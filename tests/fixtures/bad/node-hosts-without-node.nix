# expect: node pve-1: hosts must name the node itself, or the cluster cannot find it
{
  quarry.nodes.pve-1.hosts = {
    "127.0.0.1" = [ "localhost" ];
  };
}
