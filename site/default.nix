# The docs site: the pages in docs/ and spec/decisions/, plus the option list made from lib/schema.nix,
# the check messages from tests/fixtures/bad and the make targets from the Makefile.
{ pkgs, lib }:
let
  options =
    (pkgs.nixosOptionsDoc {
      options = removeAttrs (lib.evalModules { modules = [ ../lib/schema.nix ]; }).options [ "_module" ];
      # The source file of each option is not useful on the site.
      transformOptions = o: o // { declarations = [ ]; };
    }).optionsCommonMark;
in
pkgs.buildNpmPackage {
  pname = "quarry-docs";
  version = "0.2.0";
  src = lib.fileset.toSource {
    root = ./..;
    fileset = lib.fileset.unions [
      ../docs
      ../spec
      ../tests/fixtures/bad
      ../Makefile
      (lib.fileset.difference ./. (
        lib.fileset.unions [
          (lib.fileset.maybeMissing ./node_modules)
          (lib.fileset.maybeMissing ./dist)
          (lib.fileset.maybeMissing ./.astro)
          (lib.fileset.maybeMissing ./src/content/docs)
        ]
      ))
    ];
  };
  sourceRoot = "source/site";
  npmDepsHash = "sha256-DVzxeRXoY3nFWfeG9psJ0HTIJSW+nqI9hikYUSyILTk=";
  env.ASTRO_TELEMETRY_DISABLED = "1";
  preBuild = "node sync.mjs ${options}";
  installPhase = "cp -r dist $out";
}
