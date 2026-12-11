# Every packages/**/<name>.nix as flake package <name>, the one place they are
# built. A directory groups related packages (packages/os/) and holds what they
# share; a path with a component starting with `_` (packages/os/_lib/) is not a
# package, as import-tree skips it in modules/. Modules use them as
# `inputs.self.packages.${system}.<name>`; from a checkout, `nix build .#<name>`
# or `nix shell .#<name>`.
{ lib, inputs, ... }:
let
  packageFiles = lib.filter (
    file:
    let
      relative = lib.path.removePrefix ../packages file;
    in
    lib.hasSuffix ".nix" relative && !lib.any (lib.hasPrefix "_") (lib.path.subpath.components relative)
  ) (lib.filesystem.listFilesRecursive ../packages);
  filesByName = lib.groupBy (file: lib.removeSuffix ".nix" (baseNameOf file)) packageFiles;
  packageNames = lib.attrNames filesByName;
  packageFile = name: lib.head filesByName.${name};
  # The package name is the file name alone, so two files with one name in
  # different directories would otherwise silently become one package.
  nameClashes = lib.filter (files: lib.length files > 1) (lib.attrValues filesByName);
in
assert lib.assertMsg (nameClashes == [ ])
  "flake/packages.nix: files under packages/ share a package name: ${
    lib.concatMapStringsSep "; " (
      files: lib.concatMapStringsSep ", " (file: toString (lib.path.removePrefix ../. file)) files
    ) nameClashes
  }";
{
  perSystem =
    { pkgs, system, ... }:
    let
      # Packaged by its own flake; exported so every consumer names it the
      # same way as the packages below.
      nix-update-git = inputs.nix-update-git.packages.${system}.default;

      # One scope, so a package takes another by naming it as an argument
      # (os-install takes sops-tools).
      scope = lib.makeScope pkgs.newScope (
        self: lib.genAttrs packageNames (name: self.callPackage (packageFile name) { })
      );
    in
    {
      packages = lib.genAttrs packageNames (name: scope.${name}) // {
        inherit nix-update-git;
      };
    };
}
