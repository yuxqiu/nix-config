{
  inputs,
  ...
}:
{
  flake-file.inputs = {
    dms.url = "github:duxlabs-dev/dux-shell";
    dms-plugin-registry.url = "github:duxlabs-dev/dux-plugin-registry";
    danksearch.url = "github:duxlabs-dev/dux-search";
  };

  flake.modules.homeManager.dms =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      # Changes the focused niri output's brightness through DMS IPC, so DMS
      # shows its OSD. An external monitor is addressed by its DDC/CI i2c bus;
      # the built-in panel (eDP/LVDS) gets an empty device, which DMS resolves
      # to the internal panel.
      dms-brightness = pkgs.writeShellApplication {
        name = "dms-brightness";
        runtimeInputs = with pkgs; [
          jq
        ];
        text = ''
          # Prints the DMS brightness device of the focused niri output:
          # ddc:i2c-N from its connector's DDC i2c link, or nothing for the
          # built-in panel (which has such a link too) or an output without one.
          focused_output_device() {
            local connector
            connector=$(niri msg --json focused-output | jq -r '.name')

            if [[ "$connector" == eDP-* || "$connector" == LVDS-* ]]; then
              return 0
            fi

            local i2c_path
            for i2c_path in /sys/class/drm/card*-"$connector"/ddc/i2c-dev/i2c-*; do
              [[ -e "$i2c_path" ]] || continue
              echo "ddc:i2c-''${i2c_path##*/i2c-}"
              return 0
            done
          }

          action="$1" # "increment" or "decrement"
          amount="''${2:-1}"

          exec dms ipc call brightness "$action" "$amount" "$(focused_output_device)"
        '';
      };
    in
    {
      imports = [
        inputs.dms.homeModules.dank-material-shell
        inputs.dms-plugin-registry.homeModules.default
        inputs.danksearch.homeModules.dsearch
      ];
      persistence.directories = [
        # Which apps may use which global shortcuts (global-shortcuts.json). DMS
        # replaces the file by rename, so the directory is kept, not the file.
        ".config/dms"
        ".local/state/dms"
        {
          directory = ".local/share/dankcal";
          mode = "0700";
        }
      ];

      programs.dank-material-shell = {
        enable = true;
        systemd.enable = true;

        enableDynamicTheming = false;
        enableCalendarEvents = false;

        # settings.json is DMS's own file copied in unedited, so it carries
        # whatever customThemeFile DMS last wrote; this sets the one in use.
        settings = builtins.fromJSON (builtins.readFile ./configs/settings.json) // {
          customThemeFile = "${inputs.dms-plugin-registry}/themes/catppuccin/theme.json";
        };
      };

      programs.dsearch.enable = true;

      # Wallpapers for DMS's wallpaper picker to choose from.
      home.file.".wallpapers".source = ./wallpapers;

      # Restart dms service when settings or plugins are changed
      systemd.user.services.dms.Unit.X-Restart-Triggers = [
        config.xdg.configFile."dms/settings.json".source
        config.xdg.configFile."dms/plugin_settings.json".source
      ]
      ++ lib.mapAttrsToList (_: plugin: plugin.src) (
        lib.filterAttrs (_: plugin: plugin.enable) config.programs.dank-material-shell.plugins
      );

      wayland.windowManager.niri = {
        settings = {
          config-notification.disable-failed = [ ];

          # Show wallpaper on desktop and overview.
          layout.background-color = "transparent";

          _children = lib.mkMerge [
            # DMS writes this file at start: rules for its own windows (they
            # float) and the one that lets niri hand the overview's typing to
            # its launcher (focus-on-type-in-overview). DMS uses that only when
            # it finds this include in config.kdl; without it, its launcher
            # holds the keyboard while the overview is open, so niri draws every
            # window unfocused. First, so the rules here win; optional, because
            # the file is missing until DMS has run.
            (lib.mkBefore [
              {
                include = {
                  _args = [ "dms/windowrules.kdl" ];
                  _props.optional = true;
                };
              }
            ])

            (lib.mkAfter [
              {
                layer-rule = {
                  match._props.namespace = "^quickshell$";
                  place-within-backdrop = true;
                };
              }
            ])

            # A plain bar reserves its space, so only wallpaper sits under it;
            # non-xray blur would just bleed in adjacent windows. The island
            # (dms:dankisland) is left out: it is one surface with the panels
            # that open from it over windows, which should blur like every
            # other popup, at the cost of a slight tint on the bar's pills. So
            # is the dock: with auto-hide it reserves nothing and overlaps
            # windows. Ordered after the top/overlay xray=false rule in
            # niri/configs/blur.nix (mkAfter = 1500) so this one wins.
            (lib.mkOrder 1600 [
              {
                layer-rule = {
                  match._props.namespace = "^dms:bar$";
                  background-effect.xray = true;
                };
              }
            ])
          ];

          overview.workspace-shadow.off = [ ];

          binds = {
            "Mod+Space" = {
              _props.hotkey-overlay-title = "Application Launcher";
              spawn = [
                "dms"
                "ipc"
                "call"
                "spotlight"
                "toggle"
              ];
            };

            "Mod+V" = {
              _props.hotkey-overlay-title = "Clipboard Manager";
              spawn = [
                "dms"
                "ipc"
                "call"
                "clipboard"
                "toggle"
              ];
            };

            "Mod+Slash" = {
              _props.hotkey-overlay-title = "Search Keybinds";
              spawn = [
                "dms"
                "ipc"
                "call"
                "spotlight"
                "toggleQuery"
                "\\"
              ];
            };

            "Mod+Shift+Escape" = {
              _props.hotkey-overlay-title = "Lock Screen";
              spawn = [
                "dms"
                "ipc"
                "call"
                "lock"
                "lock"
              ];
            };

            "XF86AudioRaiseVolume" = {
              _props."allow-when-locked" = true;
              spawn = [
                "dms"
                "ipc"
                "call"
                "audio"
                "increment"
                "5"
              ];
            };

            "XF86AudioLowerVolume" = {
              _props."allow-when-locked" = true;
              spawn = [
                "dms"
                "ipc"
                "call"
                "audio"
                "decrement"
                "5"
              ];
            };

            "XF86AudioMute" = {
              _props."allow-when-locked" = true;
              spawn = [
                "dms"
                "ipc"
                "call"
                "audio"
                "mute"
              ];
            };

            "XF86AudioMicMute" = {
              _props."allow-when-locked" = true;
              spawn = [
                "dms"
                "ipc"
                "call"
                "audio"
                "micmute"
              ];
            };

            "XF86MonBrightnessUp" = {
              _props."allow-when-locked" = true;
              spawn-sh = "${dms-brightness}/bin/dms-brightness increment 5";
            };

            "XF86MonBrightnessDown" = {
              _props."allow-when-locked" = true;
              spawn-sh = "${dms-brightness}/bin/dms-brightness decrement 5";
            };
          };
        };
      };

      stylix.targets.dank-material-shell.enable = false;
    };
}
