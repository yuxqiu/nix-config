{
  # Sandboxed: closed source, always online and fed by other people.
  flake.modules.homeManager.zoom =
    { lib, pkgs, ... }:
    let
      # Zoom's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "us.zoom.Zoom";
        rev = "5c06a9e286a89aa99a4a2e74cf1a0d846f40d847"; # follow:branch master
        hash = "sha256-qS8bZANckmNEL25iZR8RgvCDPwp+bPtt78YzoPK9ZgA=";
      };

      startZoom = pkgs.writeShellApplication {
        name = "start-zoom";
        text = ''
          # Zoom picks X11 unless its settings say otherwise; it ignores
          # QT_QPA_PLATFORM (nixpkgs, nixos/tests/zoom-us/sway.nix).
          settings=$HOME/.config/zoomus.conf
          [[ -s $settings ]] || echo '[General]' > "$settings"
          sed -i -e '/^xwayland=/d' -e '/^\[General\]$/a xwayland=false' "$settings"
          # Chromium names this folder after its PID, which repeats in every
          # sandbox: a link opened while Zoom runs would go to a socket Zoom
          # ignores (github.com/flathub/us.zoom.Zoom/issues/445).
          rm -f "$HOME"/.zoom/data/cefcache/*/SingletonSocket
          exec /opt/zoom/ZoomLauncher "$@"
        '';
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnused
        ];
      };
    in
    {
      # The login, chats and settings.
      persistence.directories = [
        {
          directory = ".bwrapper/zoom/.zoom";
          mode = "0700";
        }
        {
          directory = ".bwrapper/zoom/config";
          mode = "0700";
        }
      ];

      programs.nix-bwrapper.apps.zoom = {
        package = pkgs.zoom-us.unpacked;
        flathubManifest = "${flathubPackaging}/us.zoom.Zoom.json";
        permissions = [
          "--nodevice=all"
          "--device=dri"
          "--device=camera"
          "--no-talk-name=org.kde.*"
          # The tray icon.
          "--talk-name=org.kde.StatusNotifierWatcher"
        ];
        bwrapper = {
          app = {
            runScript = lib.getExe startZoom;
            addPkgs = pkgs.zoom-us.args.targetPkgs pkgs ++ [
              # Zoom shares the screen on Wayland only if this answers `--version`.
              pkgs.xdg-desktop-portal
            ];
          };
          # For the process sandbox of the embedded Chromium.
          fhsenv.opts.allowNestedUserNamespaces = true;
          # Zoom looks for its files there.
          mounts.read = [
            {
              from = "${pkgs.zoom-us.unpacked}/opt";
              to = "/opt";
            }
          ];
        };
      };
    };
}
