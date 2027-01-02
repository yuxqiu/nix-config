{ inputs, ... }:
{
  # Only for its NixOS module: the package comes from nixpkgs (on
  # cache.nixos.org). The two versions need not match.
  flake-file.inputs.paseo = {
    url = "github:getpaseo/paseo?ref=v0.23.3";
    flake = false;
  };

  # The desktop app, as a client of daemons on other hosts (nixos.paseo).
  flake.modules.homeManager.paseo =
    { pkgs, ... }:
    {
      # The hosts added in the app and its window state.
      persistence.directories = [
        {
          directory = ".config/Paseo";
          mode = "0700";
        }
      ];
      home.packages = [ pkgs.paseo-desktop ];

      # nixpkgs runs the app on plain Electron, which the app takes for a
      # development run: for each window it downloads the React DevTools
      # extension from Google and adds it to every page, and the window stays
      # empty when the download fails. It skips the download when the
      # extension's directory exists, and goes on without an extension when the
      # directory holds none (packages/desktop/src/features/react-devtools.ts).
      xdg.configFile."Paseo/extensions/fmkadmapgofadopljbjfkapdkoienihi/disabled".text = "";

      # The app replaces this link when a setting is changed in it; the next
      # activation (each boot or switch) puts it back.
      xdg.configFile."Paseo/desktop-settings.json".text = builtins.toJSON {
        version = 1;
        settings = {
          # By default the app starts a daemon of its own on this machine.
          daemon.manageBuiltInDaemon = false;
          # Updates come from Nix.
          updates.mode = "off";
        };
        # Both done, so the app neither imports these settings from an older
        # version's storage nor rewrites the file at start.
        migrations = {
          legacyRendererSettingsImported = true;
          daemonStopOnQuitDefaultApplied = true;
        };
      };
    };

  # The daemon, as the host's Home Manager user.
  flake.modules.nixos.paseo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.paseo;
      hmUser = config.home-manager.users.${cfg.user};

      # Plugins run unsandboxed, in the daemon and in the apps, with all of the
      # user's access. <id> is packages/paseo/paseo-plugin-<id>.nix.
      plugins = lib.genAttrs [
        "better-paseo"
        "genui"
        "host-monitor"
      ] (id: inputs.self.packages.${pkgs.stdenv.hostPlatform.system}."paseo-plugin-${id}");
      # Under /run.
      pluginsDirectory = "paseo-plugins";
    in
    {
      # nixpkgs packages paseo but ships no module (NixOS/nixpkgs#587943 adds
      # one); upstream's defaults to pkgs.paseo. Once nixpkgs has it, evaluation
      # fails with services.paseo "already declared": switch to nixpkgs' module
      # then, and drop the `paseo` flake input.
      imports = [ "${inputs.paseo}/nix/module.nix" ];

      # PASEO_HOME: agent sessions, schedules, projects and logs.
      home-manager.users.${cfg.user}.persistence.directories = [
        {
          directory = lib.removePrefix "${hmUser.home.homeDirectory}/" cfg.dataDir;
          mode = "0700";
        }
      ];

      services.paseo = {
        enable = true;
        group = "users";
        # Agents get what a login shell of the user would give them: Home
        # Manager's session variables (opencode finds its settings through
        # OPENCODE_CONFIG), XDG_RUNTIME_DIR and the user's OpenSSH agent
        # (services.ssh-agent). A system service has no XDG_RUNTIME_DIR, and the
        # user's UID is allocated on the host, so the path (/run/user/$UID,
        # pam_systemd(8)) is made when the daemon starts. An agent's zsh sets
        # SSH_AUTH_SOCK anew from XDG_RUNTIME_DIR (Home Manager's startup files);
        # programs started without a shell read the daemon's. The socket may
        # appear later: ssh opens it on each use.
        package = pkgs.symlinkJoin {
          inherit (pkgs.paseo) pname version meta;
          paths = [ pkgs.paseo ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/paseo-server \
              --run '. ${hmUser.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh' \
              --run 'export XDG_RUNTIME_DIR="/run/user/$UID"' \
              --run 'export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/${hmUser.services.ssh-agent.socket}"'
          '';
        };
        # No login: whoever reaches the port gets a shell as the user. Only
        # `tailscale serve` is in front of it, and the hosted relay stays off.
        listenAddress = "127.0.0.1";
        openFirewall = false;
        relay.enable = false;
        # The daemon's whole config.json, written at every start: settings
        # changed in the app last until then.
        settings = {
          # Dictation and voice mode run on local speech models the daemon
          # downloads into $PASEO_HOME/models (about 1 GB); neither is used.
          features = {
            dictation.enabled = false;
            voiceMode.enabled = false;
          };
          # The default command with agy's telemetry off.
          agents.providers.antigravity.command = [
            "agy"
            "acp"
            "--disable-telemetry"
          ];
          pluginsEnabled = true;
          plugins = lib.mapAttrs (id: _: {
            source = "directory";
            path = "/run/${pluginsDirectory}/${id}";
          }) plugins;
        };
      };

      systemd.services.paseo = {
        # Agents the daemon starts find their settings linked into the home.
        after = [ "home-manager-${cfg.user}.service" ];
        # The daemon compiles the plugins at each start, before it accepts
        # connections, and for each import reads every directory above the
        # plugin. /nix/store has tens of thousands of entries, which makes that
        # take most of a minute, so the plugins are loaded from a copy.
        # The daemon's user can write to it; each start makes a new one.
        serviceConfig.RuntimeDirectory = pluginsDirectory;
        preStart = lib.concatLines (
          lib.mapAttrsToList (
            id: plugin: "cp -r --no-preserve=mode ${plugin} /run/${pluginsDirectory}/${id}"
          ) plugins
        );
      };
    };
}
