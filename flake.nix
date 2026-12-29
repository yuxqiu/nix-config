{
  description = "yuxqiu's dotfiles";

  inputs = {
    # Common
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    systems.url = "github:nix-systems/triplet";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    import-tree.url = "github:vic/import-tree";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-vscode-extensions = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    stylix = {
      url = "github:nix-community/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.systems.follows = "systems";
      # Only Stylix's GNOME Shell theme reads this input; that target is off
      # (modules/desktop/style/stylix.nix), so it is never fetched.
      inputs.gnome-shell.follows = "";
    };
    sshure = {
      url = "github:yuxqiu/sshure?ref=v0.1.6";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
      inputs.home-manager.follows = "home-manager";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    preservation.url = "github:nix-community/preservation";
    nix-secrets = {
      url = "git+ssh://git@github.com/yuxqiu/nix-secrets.git";
      flake = false;
    };
    nix-update-git = {
      url = "github:yuxqiu/nix-update-git?ref=v0.8.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    llm-agents-nix = {
      url = "github:numtide/llm-agents.nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.systems.follows = "systems";
    };
    nixvim = {
      url = "github:nix-community/nixvim";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.systems.follows = "systems";
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # All versions of every nixpkgs package that ever existed, fetched lazily.
    # See: https://fzakaria.com/2026/08/09/nixpkgs-multiverse-every-version-that-ever-existed
    multiverse.url = "github:fzakaria/nixpkgs-multiverse";

    # Linux
    nix-bwrapper = {
      url = "github:Naxdy/nix-bwrapper?ref=v1.6.0";
      inputs.nixpkgs.follows = "nixpkgs";
      # Only its docs, formatter and secrets option (unused here) read these.
      inputs.nuschtosSearch.follows = "";
      inputs.sscli.follows = "";
      inputs.treefmt-nix.follows = "";
    };
    dms = {
      url = "github:duxlabs-dev/dux-shell";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dank-greeter = {
      url = "github:duxlabs-dev/dux-greeter";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dms-plugin-registry = {
      url = "github:duxlabs-dev/dux-plugin-registry";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    danksearch = {
      url = "github:duxlabs-dev/dux-search";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    fingerprint-lid-guard = {
      url = "github:TimP4w/nix-fingerprint-lid-guard";
    };
    quicksnip = {
      url = "github:yuxqiu/quicksnip-nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.inputs.systems.follows = "systems";
    };
    nogon = {
      url = "github:asciimoo/nogon?ref=v0.23.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };
    # Follows main: the last release (v0.5.0, 2024-04) predates the runner's
    # extraArgsScript, which vm-run uses for per-run QEMU arguments.
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    quillway = {
      url = "github:yuxqiu/quillway?ref=v0.1.9";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };
    lig = {
      url = "github:KevenGoncalves/lig?ref=v1.4.12";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    headup = {
      url = "github:yuxqiu/headup?ref=v0.5.3";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    cablegram = {
      url = "github:yuxqiu/cablegram?ref=v0.3.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Rex publishes prebuilt binaries only, as one flake per release channel
    # at a fixed URL; the lock pins the release it fetched.
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } (
      inputs.import-tree [
        ./flake
        ./modules
        ./profiles
        ./globals
      ]
    );
}
