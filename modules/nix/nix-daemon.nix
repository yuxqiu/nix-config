{
  # Part of the base module, so every NixOS host gets the same daemon settings.
  flake.modules.nixos.base =
    { lib, ... }:
    {
      nix = {
        # No Nix channels: systems are built from this flake, and
        # `nix-shell -p` finds nixpkgs through NIX_PATH=nixpkgs=flake:nixpkgs
        # (the version pinned in flake.lock). Turning channels off drops the
        # channels directory from NIX_PATH and removes the nix-channel command.
        channel.enable = false;

        settings = {
          experimental-features = [
            "nix-command"
            "flakes"
          ];
          # A trusted user can set any option for the daemon, which runs as
          # root, so only root is trusted; forced so no module adds a user.
          trusted-users = lib.mkForce [ "root" ];
          auto-optimise-store = true;
          accept-flake-config = true;
          # Parallel downloads; Nix's default is 25.
          http-connections = 50;
          # Keep build inputs of live outputs, so garbage collection does not
          # throw away what a rebuild of a kept system or dev shell needs.
          keep-derivations = true;
          keep-outputs = true;
          # When free space drops below min-free during a build, collect garbage
          # until max-free is free (1 GiB and 5 GiB, in bytes).
          min-free = 1024 * 1024 * 1024;
          max-free = 5 * 1024 * 1024 * 1024;
        };

        # Delete build logs (/nix/var/log/nix/drvs) not written for 30 days;
        # a month of logs is enough to debug recent builds.
        buildLogRetention = "30d";

        gc = {
          automatic = true;
          dates = "weekly";
          options = "--delete-older-than 7d";
        };
      };
    };
}
