{
  # Nix for every NixOS host (part of the base module), and the user-side
  # cache it keeps.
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
          # Keep build inputs of live outputs, so garbage collection does not
          # throw away what a rebuild of a kept system or dev shell needs.
          keep-derivations = true;
          keep-outputs = true;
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

  flake.modules.homeManager.nix = {
    # Fetched flake inputs and the evaluation cache (several GB); without it
    # the first evaluation after a reboot downloads every input again.
    persistence.directories = [ ".cache/nix" ];
  };
}
