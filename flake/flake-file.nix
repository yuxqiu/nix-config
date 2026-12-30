# Generates flake.nix from the `flake-file` options (`nix run .#write-flake`)
# and declares the flake-wide inputs; the others are declared in the modules
# that use them (AGENTS.md).
{ inputs, ... }:
{
  imports = [
    inputs.flake-file.flakeModules.default
    # write-flake runs `flake-edit follow`: a nested input with the name of
    # one of this flake's inputs follows it, so modules need no `follows`.
    inputs.flake-file.flakeModules.auto-follow
  ];

  flake-file = {
    description = "yuxqiu's dotfiles";

    inputs = {
      flake-file.url = "github:denful/flake-file?ref=v0.8.0";
      # Its lib.mkFlake builds the outputs (outputs.nix).
      flake-parts = {
        url = "github:hercules-ci/flake-parts";
        # Not automatic: the names differ.
        inputs.nixpkgs-lib.follows = "nixpkgs";
      };
      home-manager.url = "github:nix-community/home-manager";
      import-tree.url = "github:vic/import-tree";
      nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
      systems.url = "github:nix-systems/triplet";
      # Private values of the owner; kept here although only dracaena reads them.
      nix-secrets = {
        url = "git+ssh://git@github.com/yuxqiu/nix-secrets.git";
        flake = false;
      };
    };
  };
}
