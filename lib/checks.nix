# Rules across guests that option types cannot express. Each error names the guest and the field.
{ lib }:
cfg:
let
  guests = lib.mapAttrsToList (name: g: g // { inherit name; }) cfg.guests;

  # For values that must be unique: an error for every guest after the first that uses a value.
  duplicates =
    what: valuesOf:
    let
      pairs = lib.concatMap (
        g:
        map (v: {
          inherit v;
          inherit (g) name;
        }) (valuesOf g)
      ) guests;
      firstUser = lib.foldl' (acc: p: acc // { ${p.v} = acc.${p.v} or p.name; }) { } pairs;
    in
    lib.concatMap (
      p:
      lib.optional (
        firstUser.${p.v} != p.name
      ) "guest ${p.name}: ${what} ${p.v} is also used by ${firstUser.${p.v}}"
    ) pairs;

  staticAddress = nic: lib.optional (nic.ip != "dhcp") (lib.head (lib.splitString "/" nic.ip));
in
lib.concatMap (
  g: lib.optional (!cfg.nodes ? ${g.node}) "guest ${g.name}: node ${g.node} is not in quarry.nodes"
) guests
++ lib.concatMap (
  g:
  map (path: "guest ${g.name}: mount path ${path} must be absolute") (
    lib.filter (path: !lib.hasPrefix "/" path) (lib.attrNames g.mounts)
  )
) guests
++ duplicates "vmid" (g: [ (toString g.vmid) ])
++ duplicates "MAC" (g: lib.concatMap (n: lib.optional (n.mac != null) n.mac) g.nics)
++ duplicates "address" (g: lib.concatMap staticAddress g.nics)
