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
      # disko-install from the disko input the hosts use, rather than
      # nixpkgs' release of it, so os-flash formats with the same disko
      # that generates the hosts' mounts.
      # disko-install runs its body as `if main "$@"; then`, and bash ignores
      # `set -e` inside a condition, so a failed step (formatting, mounting)
      # does not stop it.
      # Run main as a plain command so the first failure stops it. The
      # replacement fails the build once upstream changes these lines; then
      # check whether it still needs this and drop or update it.
      # Second, install-cli.nix takes the format and mount scripts from the
      # target system, so for a host of another architecture their tools
      # (mkfs, btrfs, sgdisk) run under qemu-user, which lacks ioctls they
      # use: btrfs-progs 7.3 creates subvolumes with
      # BTRFS_IOC_SUBVOL_CREATE_V2 (libbtrfsutil/subvolume.c), absent from
      # QEMU 11.1's linux-user/ioctls.h ("Inappropriate ioctl for device").
      # Build them for the machine running disko-install, which runs them
      # (disko's `_scripts` takes any pkgs), with no config or overlays from
      # the user running it; the system installed is unchanged. Same failure
      # rule as above.
      disko = inputs.disko.packages.${system}.disko.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace install-cli.nix --replace-fail \
            'inherit (diskoSystem.config.system.build) formatScript mountScript diskoScript;' \
            'inherit
              (diskoSystem.config.disko.devices._scripts {
                pkgs = import originalSystem.pkgs.path {
                  system = builtins.currentSystem;
                  config = { };
                  overlays = [ ];
                };
              })
              formatScript
              mountScript
              diskoScript
              ;'

          substituteInPlace disko-install --replace-fail \
            'if main "$@"; then
            echo "disko-install succeeded"
            exit 0
          else
            echo "disko-install failed" >&2
            exit 1
          fi' \
            'main "$@"
          echo "disko-install succeeded"'
        '';
      });

      # One scope, so a package takes another by naming it as an argument
      # (os-install takes sops-tools, os-flash takes disko).
      scope = lib.makeScope pkgs.newScope (
        self:
        { inherit disko; } // lib.genAttrs packageNames (name: self.callPackage (packageFile name) { })
      );
    in
    {
      packages = lib.genAttrs packageNames (name: scope.${name}) // {
        inherit disko nix-update-git;
      };
    };
}
