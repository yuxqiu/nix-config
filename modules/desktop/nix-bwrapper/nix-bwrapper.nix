{ inputs, ... }:
{
  flake-file.inputs.nix-bwrapper = {
    url = "github:Naxdy/nix-bwrapper?ref=v1.6.0";
    # Only its docs, formatter and secrets option (unused here) read these.
    inputs.nuschtosSearch.follows = "";
    inputs.sscli.follows = "";
    inputs.treefmt-nix.follows = "";
  };

  # Chosen apps from nixpkgs in a nix-bwrapper sandbox, with the permissions
  # Flathub gives them. An app sees its own data (~/.bwrapper/<name>), the
  # portals and what it is granted; not the rest of the home directory.
  flake.modules.homeManager.nix-bwrapper =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (inputs.nix-bwrapper.lib.mkNixBwrapper pkgs) mkBwrapper;
      waySecure = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.way-secure;
      permissionSet = import ./_permissions.nix { inherit lib; };

      # Reading YAML makes evaluation build this small conversion.
      readManifest =
        manifest:
        lib.importJSON (
          pkgs.runCommandLocal "flathub-manifest.json" { nativeBuildInputs = [ pkgs.yj ]; } ''
            yj -yj < ${manifest} > $out
          ''
        );

      # Not permissions: environment variables, whose values here name paths of
      # Flatpak's runtime (Slack's XCURSOR_PATH is /run/host/...), and metadata
      # for Flatpak itself.
      manifestFlags =
        manifest:
        lib.filter (
          flag: !lib.hasPrefix "--env=" flag && !lib.hasPrefix "--metadata=" flag
        ) (readManifest manifest).finish-args;

      # It ends up in the launcher and its paths.
      manifestId =
        manifest:
        let
          content = readManifest manifest;
          id = content.app-id or content.id;
        in
        if builtins.match "[A-Za-z0-9._-]+" id != null then
          id
        else
          throw "nix-bwrapper: ${manifest} has an invalid app ID";

      folderRoots = {
        "~" = "$HOME";
        xdg-config = "$HOME/.config";
        xdg-cache = "$HOME/.cache";
        xdg-data = "$HOME/.local/share";
        xdg-run = "$XDG_RUNTIME_DIR";
        xdg-desktop = config.xdg.userDirs.desktop;
        xdg-documents = config.xdg.userDirs.documents;
        xdg-download = config.xdg.userDirs.download;
        xdg-music = config.xdg.userDirs.music;
        xdg-pictures = config.xdg.userDirs.pictures;
        xdg-public-share = config.xdg.userDirs.publicShare;
        xdg-templates = config.xdg.userDirs.templates;
        xdg-videos = config.xdg.userDirs.videos;
      };

      grantsOf =
        app:
        permissionSet.toBwrapper {
          inherit folderRoots;
          permissions = permissionSet.fromFlags (
            lib.optionals (app.flathubManifest != null) (manifestFlags app.flathubManifest)
            ++ [
              # Flathub grants it for X11 shared memory; there is no X11 here.
              "--unshare=ipc"
              # GVfs reaches mounted remotes and files outside the sandbox.
              "--no-talk-name=org.gtk.vfs.*"
              "--nofilesystem=xdg-run/gvfs"
              "--nofilesystem=xdg-run/gvfsd"
            ]
            ++ app.permissions
          );
        };

      sandboxed =
        name: app:
        let
          grants = grantsOf app;
        in
        mkBwrapper {
          imports = [
            grants.module
            {
              app = {
                # The command and data folder are named after the app here: a
                # package renamed in nixpkgs would leave its kept data behind.
                bwrapPath = name;
                runScript = lib.mkDefault name;
                package = app.package // {
                  pname = name;
                  # nix-bwrapper would add them, headers and build tools included.
                  # The app's own wrapper names what it needs.
                  buildInputs = [ ];
                  # The sandbox has a single output, so others (a man page) can't
                  # be installed.
                  meta = removeAttrs app.package.meta [ "outputsToInstall" ];
                };
              };
            }
            (desktopApp app)
            filteredEnvironment
            (lib.optionalAttrs (app.flathubManifest != null) { app.id = manifestId app.flathubManifest; })
            (lib.optionalAttrs grants.wayland restrictedWayland)
            (onlyDevices grants.devices)
            (lib.optionalAttrs (grants.devices != [ ]) deviceDescriptions)
            (lib.optionalAttrs grants.network networkInFlatpakInfo)
            (lib.optionalAttrs app.readOnlyHome readOnlyHome)
            app.bwrapper
          ];
        };

      forwardFiles = pkgs.writeShellApplication {
        name = "forward-files";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.systemd
        ];
        text = builtins.readFile ./_forward-files.sh;
      };

      # The parts below use options nix-bwrapper marks internal (`script.preCmds`,
      # `fhsenv.bwrap.baseArgs` and `additionalArgs`), as it has no public ones for
      # what they do; check them when updating it. App modules don't use them.

      desktopApp =
        { shareFolderOfOpenedFile, ... }:
        { config, ... }:
        {
          app.renameDesktopFile = true;
          # Apps open links with xdg-open; the variable makes it ask the portal,
          # which opens them in the browser outside the sandbox.
          app.addPkgs = [ pkgs.xdg-utils ];
          app.env.NIXOS_XDG_OPEN_USE_PORTAL = "1";
          script.preCmds.stage1 = ''
            mapfile -d "" -t arguments < <(${lib.getExe forwardFiles} ${config.app.id} ${
              if shareFolderOfOpenedFile then "folder" else "file"
            } ${
              lib.concatMapStringsSep " " (mount: ''"${mount.from}"'') (
                config.mounts.read ++ config.mounts.readWrite
              )
            } -- "$@")
            wait "$!" || exit 1
            set -- "''${arguments[@]}"
            # bwrap follows links, so another app that can write above a granted
            # folder could lead this one anywhere.
            for folder in ${
              lib.concatMapStringsSep " " (mount: ''"${mount.from}"'') config.mounts.readWrite
            }; do
              if [[ -L $folder ]]; then
                echo "${config.app.id}: $folder is a link, not a folder" >&2
                exit 1
              fi
            done
            # bwrap fails when the sandbox lacks the current folder.
            cd "$HOME"
          '';
          fhsenv = {
            performDesktopPostInstall = true;
            # A desktop file that starts the package by path would skip the
            # sandbox. What is left must be a command of the wrapper.
            extraInstallCmds = lib.mkAfter ''
              sed -i -E 's|^((Try)?Exec=)[^ ]*/|\1|' $out/share/applications/*.desktop
              # Tells the file manager what the app's own file types are.
              if [[ -d ${config.app.package}/share/mime/packages ]]; then
                mkdir -p $out/share/mime
                ln -s ${config.app.package}/share/mime/packages $out/share/mime
              fi
              # D-Bus activation would look for a service the wrapper does not install.
              sed -i /^DBusActivatable=/d $out/share/applications/*.desktop
              sed -nE 's/^(Try)?Exec=([^ ]+).*/\2/p' $out/share/applications/*.desktop |
                while read -r command; do
                  if [[ ! -x "$out/bin/$command" ]]; then
                    echo "nix-bwrapper: the desktop file starts $command, which is not sandboxed" >&2
                    exit 1
                  fi
                done
            '';
          };

          # Portals need both. The names are the ones Flatpak gives every app
          # (flatpak-context.c, flatpak-run-dbus.c).
          flatpak.enable = true;
          dbus.enable = true;
          dbus.session = {
            owns = [
              "${config.app.id}.*"
              "org.mpris.MediaPlayer2.${config.app.id}.*"
            ];
            calls = [ "org.freedesktop.portal.*=*" ];
            broadcasts = [ "org.freedesktop.portal.*=@/org/freedesktop/portal/*" ];
          };

          mounts = {
            read = [
              "$HOME/.config/fontconfig"
              # Where the Pictures, Videos and other user folders are.
              "$HOME/.config/user-dirs.dirs"
              "$HOME/.config/gtk-3.0"
              "$HOME/.config/gtk-4.0"
              "$HOME/.icons"
              # The owner's Compose key sequences.
              "$HOME/.XCompose"
              # GTK 3 looks for it here before using the portals (gtkprivate.c).
              {
                from = "$HOME/.bwrapper/${config.app.bwrapPath}/.flatpak-info";
                to = "$XDG_RUNTIME_DIR/flatpak-info";
              }
            ];
            sandbox = [
              {
                name = "config";
                path = "$HOME/.config";
              }
              {
                name = "local";
                path = "$HOME/.local";
              }
              # Apps expect their data folder to exist, as under Flatpak.
              {
                name = "local/share";
                path = "$HOME/.local/share";
              }
              {
                name = "cache";
                path = "$HOME/.cache";
              }
            ];
          };
        };

      # Session variables an app gets; any other may hold a secret and is
      # dropped. An app's own go in its `bwrapper.app.env`.
      sessionVariables = [
        "HOME"
        "USER"
        "LOGNAME"
        "XDG_RUNTIME_DIR"
        "XDG_CURRENT_DESKTOP"
        "XDG_SESSION_TYPE"
        # Lets the window opened by a launcher or a link take focus.
        "XDG_ACTIVATION_TOKEN"
        "DESKTOP_STARTUP_ID"
        # Language and time.
        "LANG"
        "LANGUAGE"
        "\${!LC_@}"
        "LOCALE_ARCHIVE"
        "LOCALE_ARCHIVE_2_27"
        "TZ"
        # Icons, themes and cursors.
        "XDG_DATA_DIRS"
        "XCURSOR_PATH"
        "XCURSOR_SIZE"
        "XCURSOR_THEME"
        # Input methods.
        "GTK_IM_MODULE"
        "QT_IM_MODULE"
        "XMODIFIERS"
        # Choices the session makes for every app.
        "DO_NOT_TRACK"
        "GTK_A11Y"
        "NO_AT_BRIDGE"
      ];

      # bwrap applies these in order, so clearing comes before nix-bwrapper's
      # own `--setenv`s. PATH is set because the sandbox's /etc/profile appends
      # it, and an empty one would add the current folder to the search path.
      filteredEnvironment = {
        script.preCmds.stage4 = ''
          environment=(--clearenv --setenv PATH /usr/bin)
          for variable in ${lib.concatStringsSep " " sessionVariables}; do
            if [[ -v $variable ]]; then
              environment+=(--setenv "$variable" "''${!variable}")
            fi
          done
        '';
        fhsenv.bwrap.baseArgs = lib.mkBefore [ ''"''${environment[@]}"'' ];
      };

      # GLib reads the network permission from here and reports being offline
      # without it.
      networkInFlatpakInfo =
        { config, ... }:
        {
          script.preCmds.stage1 = lib.mkAfter ''
            printf '\n[Context]\nshared=network;\n' >> "$HOME/.bwrapper/${config.app.bwrapPath}/.flatpak-info"
          '';
        };

      # A Wayland socket the compositor creates for a restricted client, which
      # cannot capture the screen, read the clipboard unfocused or inject input
      # (nix-bwrapper's `sockets.wayland` binds the unrestricted ones). The
      # compositor drops it once the launcher, holding the pipe's write end, is
      # gone. way-secure exits as soon as the compositor has accepted the
      # socket; without one the app does not start.
      restrictedWayland =
        { config, ... }:
        let
          socket = "$XDG_RUNTIME_DIR/app/${config.app.id}/wayland";
        in
        {
          app.env.WAYLAND_DISPLAY = "wayland-0";
          script.preCmds.stage3 = ''
            ${pkgs.coreutils}/bin/rm -f "${socket}"
            exec {wayland_context}> >(exec ${lib.getExe waySecure} \
              --socket-path "${socket}" --close-fd 0 \
              --sandbox-engine nix-bwrapper --app-id ${config.app.id})
            if ! wait "$!"; then
              echo "${config.app.id}: the compositor gave no restricted Wayland socket" >&2
              exit 1
            fi
          '';
          fhsenv.bwrap.additionalArgs = [ ''--bind "${socket}" "$XDG_RUNTIME_DIR/wayland-0"'' ];
        };

      readOnlyHome.fhsenv.bwrap.additionalArgs = lib.mkMerge [
        # One page, the smallest tmpfs: an app that puts temporary files where
        # most space is free (File Roller) must not choose this folder.
        (lib.mkBefore [ "--size 4096 --tmpfs /home" ])
        # Last, because the folders are mounted inside. They stay writable.
        (lib.mkAfter [ "--remount-ro /home" ])
      ];

      # What drivers and libraries identify a device by: the folders Flatpak
      # gives every app (flatpak-run.c).
      deviceDescriptions.mounts.read = [
        "/sys/block"
        "/sys/bus"
        "/sys/class"
        "/sys/dev"
        "/sys/devices"
      ];

      # nix-bwrapper binds the host's /dev, so a minimal one goes on top, with
      # the granted devices present at launch.
      onlyDevices = paths: {
        script.preCmds.stage3 = ''
          device_binds=()
          for device in ${lib.concatStringsSep " " paths}; do
            device_binds+=(--dev-bind-try "$device" "$device")
          done
        '';
        fhsenv.bwrap.additionalArgs = [
          "--dev /dev"
          ''"''${device_binds[@]}"''
        ];
      };
    in
    {
      options.programs.nix-bwrapper.apps = lib.mkOption {
        default = { };
        description = "Apps installed in a nix-bwrapper sandbox.";
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              package = lib.mkOption {
                type = lib.types.package;
                description = "The app to sandbox.";
              };
              flathubManifest = lib.mkOption {
                type = lib.types.nullOr lib.types.path;
                description = "The app's Flathub manifest (YAML or JSON), which gives its permissions and app ID; null for an app Flathub doesn't have, which starts with no permissions.";
              };
              permissions = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                example = [ "--nodevice=all" ];
                description = "Changes to those permissions, as `flatpak override` flags applied in order. `--device=camera` (V4L2 cameras) is an addition to Flatpak's.";
              };
              readOnlyHome = lib.mkOption {
                type = lib.types.bool;
                default = false;
                description = "Whether the sandbox's temporary home directory is read-only, so that saving there fails. Otherwise the file is lost when the app closes. For apps whose file dialogs are not the portal's.";
              };
              shareFolderOfOpenedFile = lib.mkOption {
                type = lib.types.bool;
                default = false;
                description = "Whether opening a file outside the folders the app sees shares the file's whole folder with it, to read and write, instead of the file alone. For apps that save new files next to it, which are lost otherwise, or show its neighbours. Files directly in the home directory, in hidden folders, in the session's runtime folder or in another user's folder (/tmp) are always shared alone.";
              };
              bwrapper = lib.mkOption {
                type = lib.types.deferredModule;
                default = { };
                description = "nix-bwrapper options for everything Flatpak permissions don't cover.";
              };
            };
          }
        );
      };

      config = {
        # The permissions given to apps through the portals, such as the camera
        # and screen sharing. xdg-permission-store keeps them in Flatpak's folder.
        persistence.directories = [
          {
            directory = ".local/share/flatpak/db";
            mode = "0700";
          }
        ];

        home.packages = lib.mapAttrsToList sandboxed config.programs.nix-bwrapper.apps;

        assertions = lib.mapAttrsToList (
          name: app:
          let
            inherit (grantsOf app) rejected;
          in
          {
            assertion = rejected == [ ];
            message = ''
              programs.nix-bwrapper.apps.${name}: some permissions can't be granted.
              Drop them in `permissions`, and grant what the app needs in another way: ${toString rejected}'';
          }
        ) config.programs.nix-bwrapper.apps;

        warnings = lib.optional (pkgs ? way-secure) ''
          nix-bwrapper.nix: nixpkgs has way-secure now. Use pkgs.way-secure and
          remove packages/way-secure.nix and this warning.
        '';
      };
    };
}
