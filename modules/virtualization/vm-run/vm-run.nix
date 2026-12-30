# vm-run: throwaway microVMs built from templates (the launcher is
# ./_launcher.nix).
#
# Each guest is NixOS modules built into microvm.nix's runner: the guest
# base (./_guest.nix), the backend the host names (`programs.vm-run.backend`:
# the hypervisor and its device policy, ./_backends/<name>.nix), the host's
# own guest settings (`programs.vm-run.guest`, such as its named CPU) and a
# template from `programs.vm-run.templates` (the workload, with no
# hypervisor details). Templates live in ./templates, one file each.
{ inputs, ... }:
{
  flake-file.inputs = {
    # Follows main: the last release (v0.5.0, 2024-04) predates the runner's
    # extraArgsScript, which vm-run uses for per-run QEMU arguments.
    microvm.url = "github:microvm-nix/microvm.nix";
    preservation.url = "github:nix-community/preservation";
  };

  flake.modules.homeManager.vm-run =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.programs.vm-run;

      guestDefinition = import ./_guest.nix { inherit inputs pkgs; };
      # Backend names: the files in ./_backends.
      backends = map (lib.removeSuffix ".nix") (lib.attrNames (builtins.readDir ./_backends));
      inherit (guestDefinition) guest;

      # What the launcher needs from a template: the program that starts its
      # VM (microvm.nix's runner, which also starts its share servers), its
      # seed programs and its storage name.
      launcherTemplate =
        _: template:
        let
          guestConfig =
            (inputs.nixpkgs.lib.nixosSystem {
              modules = [
                guestDefinition.module
                (import ./_backends/${cfg.backend}.nix { inherit inputs; })
                cfg.guest
                template
              ];
            }).config;
        in
        {
          runner = "${guestConfig.microvm.declaredRunner}/bin/microvm-run";
          inherit (guestConfig.vm-run) seeds storage;
        };
    in
    {
      options.programs.vm-run = {
        backend = lib.mkOption {
          type = lib.types.enum backends;
          description = "The hypervisor backend guests run on (./_backends/<name>.nix).";
        };
        guest = lib.mkOption {
          type = lib.types.deferredModule;
          default = { };
          description = "NixOS settings this host adds to every guest, such as the named microvm.cpu its backend asks for.";
        };
        templates = lib.mkOption {
          type = lib.types.attrsOf lib.types.deferredModule;
          description = "vm-run templates: NixOS modules added to the guest base, by template name.";
        };
      };

      config = {
        # .cache/vm-run is not kept for its contents (each run deletes its
        # own directory) but so that runs' disk images live on disk rather
        # than in the tmpfs home. .local/share/vm-run holds the templates'
        # storage directories (vm-run.storage).
        persistence.directories = [
          ".cache/vm-run"
          ".local/share/vm-run"
        ];

        home.packages = [
          (pkgs.callPackage ./_launcher.nix {
            inherit guest;
            templates = lib.mapAttrs launcherTemplate cfg.templates;
          })
        ];
      };
    };
}
