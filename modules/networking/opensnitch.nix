{
  flake.modules.homeManager.opensnitch =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      home.packages = [ pkgs.opensnitch-ui ];

      services.opensnitch-ui.enable = true;
      # opensnitch-ui 1.8.0 aborts when a prompt opens and Qt cannot tell
      # which screen the cursor is on (always so on Wayland):
      # dialogs/prompt move_popup calls availableGeometry() on the None that
      # virtualSiblingAt() returns. Restarted so the next connection still
      # gets a prompt. Upstream master checks for None; no release has it yet.
      systemd.user.services.opensnitch-ui = {
        Service = {
          Restart = "on-failure";
          # 5 restarts 5 s apart take 25 s, past systemd's default start
          # limit (5 starts in 10 s, DefaultStartLimitBurst and
          # DefaultStartLimitIntervalSec), so repeated crashes are retried
          # rather than leaving the service stopped.
          RestartSec = "5";
        };
      };
      warnings = lib.optional (lib.versionOlder "1.8.0" pkgs.opensnitch-ui.version) "modules/networking/opensnitch.nix: opensnitch-ui is now ${pkgs.opensnitch-ui.version}. If its dialogs/prompt move_popup checks virtualSiblingAt() for None, remove Restart/RestartSec from the opensnitch-ui unit and this warning.";

      wayland.windowManager.niri.settings._children = lib.mkAfter [
        {
          window-rule = {
            match._props."app-id" = "opensnitch_ui";
            open-floating = true;
            background-effect.blur = true;
            opacity = config.stylix.opacity.popups;
            # menu translucency comes from modules/desktop/style/qt.nix
            popups.background-effect.blur = true;
          };
        }
      ];
    };

  flake.modules.nixos.opensnitch =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ebpf = config.boot.kernelPackages.opensnitch-ebpf;
    in
    {
      persistence.directories = [ "/var/lib/opensnitch" ];
      services.opensnitch.enable = true;

      # TEMP: opensnitch 1.8.0's ebpf_prog/Makefile compiles to host-target
      # bitcode and then runs `llc -march=bpf`; LLVM 23's llc rejects the
      # x86 DataLayout ("Target-incompatible DataLayout",
      # https://hydra.nixos.org/build/358593927). LLVM 22 builds it. Replaces
      # the module's default, which reads boot.kernelPackages.opensnitch-ebpf.
      services.opensnitch.settings.Ebpf.ModulesPath = "${
        ebpf.override {
          llvmPackages = pkgs.llvmPackages_22;
          clang-tools = pkgs.llvmPackages_22.clang-tools;
        }
      }/etc/opensnitchd";
      warnings =
        lib.optional (pkgs.opensnitch.version != "1.8.0")
          "modules/networking/opensnitch.nix: opensnitch is now ${pkgs.opensnitch.version}. If boot.kernelPackages.opensnitch-ebpf builds with nixpkgs' default LLVM, remove the Ebpf.ModulesPath override and this warning.";

      # Connections no rule matches are denied whenever no UI answers (before
      # login, or after the UI is stopped or replaced by another process
      # serving its socket), instead of allowed.
      services.opensnitch.settings.DefaultAction = "deny";
    };
}
