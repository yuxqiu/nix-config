# vm-run: throwaway microVMs built from templates (the launcher is
# ./_launcher.nix).
#
# Each template in `programs.vm-run.templates` is a NixOS module added to the
# guest base below and built into a microvm.nix runner. Templates live in
# ./templates, one file each.
{ inputs, ... }:
{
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
      inherit (guestDefinition) guest virtiofsShares;

      # What the launcher needs from a template: the program that starts its
      # VM, its seed programs and its storage name.
      launcherTemplate =
        name: template:
        let
          guestConfig =
            (inputs.nixpkgs.lib.nixosSystem {
              modules = [
                guestDefinition.module
                template
              ];
            }).config;
          # One virtiofsd per share, as the user QEMU runs as, in QEMU's
          # namespaces (so it sees the directories vm-run maps into `work`).
          # vm-run's namespaces already confine it, so it starts no sandbox
          # of its own. It exits when QEMU disconnects, and vm-run's stop
          # kills it with QEMU's process group. Each socket is waited for
          # (polled) before QEMU starts, as QEMU connects at startup.
          # --announce-submounts: the guest sees filesystems mounted inside a
          # share (the directories vm-run maps into `work`) as separate ones,
          # so their inode numbers do not collide.
          # The flags follow microvm.nix's own virtiofsd-run script.
          # Socket paths are relative, to the run directory, where both
          # virtiofsd and QEMU start.
          startVirtiofsd = share: ''
            ${lib.getExe pkgs.virtiofsd} --socket-path=${share.socket} \
              --shared-dir="${share.source}" --sandbox=none --cache=${share.cache} \
              --announce-submounts ${lib.optionalString share.posixAcl "--posix-acl --xattr"} \
              ${lib.optionalString share.readOnly "--readonly"} ${lib.escapeShellArgs share.extraArgs} &
            pid=$!
            until [ -S ${share.socket} ]; do
              kill -0 "$pid" 2>/dev/null || { echo "vm-run: virtiofsd for ${share.tag} exited" >&2; exit 1; }
              sleep 0.05
            done
          '';
        in
        {
          runner = pkgs.writeShellScript "vm-run-${name}-start" ''
            set -eu
            ${lib.concatMapStrings startVirtiofsd (virtiofsShares guestConfig)}
            exec ${guestConfig.microvm.declaredRunner}/bin/microvm-run
          '';
          inherit (guestConfig.vm-run) seeds storage;

        };
    in
    {
      options.programs.vm-run = {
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
