# expect: storage share: type nfs needs server and export
{
  quarry = {
    nodes.pve-1 = { };
    storage.share = {
      type = "nfs";
      server = "10.0.0.5";
      content = [ "images" ];
    };
  };
}
