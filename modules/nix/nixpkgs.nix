{
  lib,
  config,
  inputs,
  ...
}:
let
  # Overlays every package set gets, the multiverse's included.
  baseOverlays = [
    inputs.nix-vscode-extensions.overlays.default
  ];

  # multiverse.lock (nixpkgs-multiverse's lock format, `mvs lock`): packages
  # taken from an older nixpkgs revision because cache.nixos.org lacks
  # nixpkgs' build of them (it failed, or Hydra did not build it). Pinned by
  # hand; `prune-pins` (modules/nix/os.nix, run by os-update) removes each
  # pin once cache.nixos.org has nixpkgs' own build of it.
  #
  # The pinned packages come from baseOverlays only: with this overlay in
  # them, a pinned package would resolve to itself.
  #
  # A pin's name is an attribute path, as readLock resolves it
  # (`pkgsStatic.qemu-user`): the overlay replaces the package at that path
  # and keeps the rest of the set it is in.
  pinsOverlay =
    final: prev:
    let
      pins = inputs.multiverse.lib.readLock {
        inherit (final.stdenv.hostPlatform) system;
        inherit (config.nixpkgs) config;
        overlays = baseOverlays;
        file = ../../multiverse.lock;
      };
      updates = lib.mapAttrsToList (name: pinned: {
        path = lib.splitString "." name;
        update = _: pinned;
      }) pins;
      updated = lib.updateManyAttrsByPath updates prev;
    in
    lib.genAttrs (lib.unique (map (u: lib.head u.path) updates)) (name: updated.${name});
in
{
  config.flake-file.inputs = {
    nix-vscode-extensions.url = "github:nix-community/nix-vscode-extensions";
    # All versions of every nixpkgs package that ever existed, fetched lazily.
    # See: https://fzakaria.com/2026/08/09/nixpkgs-multiverse-every-version-that-ever-existed
    multiverse.url = "github:fzakaria/nixpkgs-multiverse";
  };

  # The nixpkgs config and overlays of every package set this flake builds:
  # perSystem `pkgs` (flake packages, apps, checks), the NixOS systems and
  # their Home Manager users.
  options.nixpkgs = {
    config = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      description = "nixpkgs `config` for every package set this flake builds.";
    };
    overlays = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      description = "nixpkgs overlays for every package set this flake builds.";
    };
  };

  config.nixpkgs = {
    config.allowUnfree = true;
    overlays = baseOverlays ++ [ pinsOverlay ];
  };

  config.perSystem =
    { system, ... }:
    {
      _module.args.pkgs = import inputs.nixpkgs {
        inherit system;
        inherit (config.nixpkgs) config overlays;
      };
    };
}
