# vm-run template `agent`: the hosts' coding agents with their config (the
# `agents` Home Manager module), their own logins and state kept across runs
# (storage `agent`, separate from the host's), internet, and a working `nix`
# so an agent can fetch any tool it lacks (`nix shell nixpkgs#<pkg>`,
# `nix run`).
{ config, inputs, ... }:
let
  inherit (config.flake.modules) generic homeManager;
in
{
  flake.modules.homeManager.vm-run =
    { pkgs, ... }:
    {
      programs.vm-run.templates.agent =
        { config, ... }:
        {
          imports = [ inputs.home-manager.nixosModules.home-manager ];

          vm-run = {
            internet = true;
            # The agent modules' `persistence` paths: each agent's login,
            # install ids and settings it writes itself. Logging in once in
            # a guest keeps the login for later runs.
            storage = "agent";
          };

          microvm = {
            vcpu = 4;
            mem = 8192;
            # Store paths fetched in the guest go to an overlay on a disk
            # image in the run's directory, which is deleted with the run.
            # Images are sparse (created with truncate), so the size is a
            # ceiling.
            writableStoreOverlay = "/nix/.rw-store";
            volumes = [
              {
                image = "nix-store-overlay.img";
                mountPoint = "/nix/.rw-store";
                size = 40 * 1024;
              }
            ];
          };

          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            users.${config.vm-run.user} =
              { config, ... }:
              {
                # generic.base declares `persistence`, which the agent
                # modules set and vm-run.storage keeps.
                imports = [
                  generic.base
                  homeManager.agents
                ];
                # Home Manager's own release: it accepts only releases it knows,
                # and on unstable it can lag behind nixpkgs' release.
                home.stateVersion = config.home.version.release;
              };
          };

          nix = {
            enable = true;
            settings = {
              experimental-features = [
                "nix-command"
                "flakes"
              ];
              # Only the local registry below: `nixpkgs` must not resolve to
              # whatever the global registry points at today.
              flake-registry = "";
            };
            # `nix shell nixpkgs#<pkg>` uses the same nixpkgs as the guest, so
            # most fetches are store paths the guest already has or the
            # binary cache serves.
            registry.nixpkgs.to = {
              type = "path";
              inherit (pkgs) path;
            };
            nixPath = [ "nixpkgs=${pkgs.path}" ];
          };
        };
    };
}
