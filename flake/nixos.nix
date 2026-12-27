{
  lib,
  config,
  inputs,
  withSystem,
  ...
}:

{
  options.configurations.nixos = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          system = lib.mkOption {
            type = lib.types.str;
            example = "aarch64-linux";
            description = "Target system/platform for this NixOS configuration";
          };

          stateVersion = lib.mkOption {
            type = lib.types.str;
            description = "NixOS system state version";
          };

          homeManager = lib.mkOption {
            type = lib.types.nullOr (
              lib.types.submodule {
                options = {
                  username = lib.mkOption {
                    type = lib.types.str;
                    description = "Username for the home-manager user";
                  };

                  stateVersion = lib.mkOption {
                    type = lib.types.str;
                    description = "Home Manager state version";
                  };

                  modules = lib.mkOption {
                    type = lib.types.listOf lib.types.deferredModule;
                    default = [ ];
                    description = "List of home-manager modules to include for this NixOS configuration";
                  };
                };
              }
            );
            default = null;
            description = "Home Manager configuration for this host's primary user, or null for a headless/root-only host";
          };

          modules = lib.mkOption {
            type = lib.types.listOf lib.types.deferredModule;
            default = [ ];
            description = "List of modules for this NixOS configuration";
          };
        };
      }
    );

    default = { };
  };

  config.flake.nixosConfigurations =
    let
      # A file of host `name`; packages/os/_lib/host.sh (host_files) names
      # the same secrets and hardware files for the os-* tools.
      hostFile = name: file: ../profiles/hosts + "/${name}/${file}";
    in
    lib.mapAttrs (
      name: cfg:
      withSystem cfg.system (
        { pkgs, mv, ... }:
        inputs.nixpkgs.lib.nixosSystem {
          specialArgs = {
            inherit mv;
          };
          # Every host gets the flake-wide facts (generic.base), the flake's
          # per-system pkgs (built from config.nixpkgs in
          # modules/nix/nixpkgs.nix), and its secrets file
          # profiles/hosts/<host>/secrets/<host>.yaml.
          modules = [
            config.flake.modules.generic.base
            {
              system.stateVersion = cfg.stateVersion;
              nixpkgs.pkgs = pkgs;
              sops.defaultSopsFile = hostFile name "secrets/${name}.yaml";
            }
          ]
          ++ cfg.modules
          # Detected hardware: the output of `nixos-generate-config
          # --no-filesystems` (written by os-install and os-bootstrap), replaced
          # whole, never edited; mounts are in the host's disks.nix. It is a
          # NixOS module, not a flake-parts one, so its name starts with "_" for
          # import-tree to skip it and it is imported here.
          ++ lib.optional (builtins.pathExists (hostFile name "_hardware-configuration.nix")) (
            hostFile name "_hardware-configuration.nix"
          )
          ++ (lib.optional (cfg.homeManager != null) {
            home-manager.users.${cfg.homeManager.username} = {
              imports = cfg.homeManager.modules;
              home.stateVersion = cfg.homeManager.stateVersion;
            };
            home-manager.extraSpecialArgs = { inherit mv; };
            # Home Manager evaluates its own nixpkgs, so the facts and the
            # nixpkgs config are passed in again. Not useGlobalPkgs: Stylix's
            # Home Manager module adds nixpkgs overlays, which that refuses.
            home-manager.sharedModules = [
              config.flake.modules.generic.base
              {
                nixpkgs = { inherit (config.nixpkgs) config overlays; };
              }
            ];
          });
        }
      )
    ) config.configurations.nixos;
}
