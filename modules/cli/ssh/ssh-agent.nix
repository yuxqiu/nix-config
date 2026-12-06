{ inputs, ... }:
{
  flake.modules.homeManager.ssh-agent =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      clearSshKeys = pkgs.writeShellScript "clear-ssh-keys" ''
        sock="$XDG_RUNTIME_DIR/${config.services.ssh-agent.socket}"
        if [ -S "$sock" ]; then
          SSH_AUTH_SOCK="$sock" ${pkgs.openssh}/bin/ssh-add -D
        fi
      '';

      watchSuspend = pkgs.writeShellScript "watch-suspend-and-clear-ssh-keys" ''
        set -euo pipefail

        ${pkgs.glib}/bin/gdbus monitor \
          --system \
          --dest org.freedesktop.login1 \
          --object-path /org/freedesktop/login1 \
        | while read -r line; do
            case "$line" in
              *PrepareForSleep*true*)
                ${clearSshKeys}
                ;;
            esac
          done
      '';
    in
    {
      # Run by hand around a command that adds keys to the agent (e.g.
      # `ssh-agent-ac pass-cli ssh-agent load …`), so each use of those keys
      # needs confirmation.
      home.packages = [ inputs.ssh-agent-ac.packages.${pkgs.stdenv.hostPlatform.system}.ssh-agent-ac ];

      services.ssh-agent = {
        enable = true;

        askpassword = {
          enable = true;
          program = "${pkgs.seahorse}/libexec/seahorse/ssh-askpass";
        };
      };

      systemd.user.services.ssh-agent = {
        Install.WantedBy = lib.mkForce [ "graphical-session.target" ];
        Unit = {
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
      };

      systemd.user.services.ssh-agent-suspend-clear = {
        Unit = {
          Description = "Clear SSH agent keys before suspend";
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = "${watchSuspend}";
          # Keys are cleared only while this watcher runs, so it comes back
          # whenever gdbus exits. 5 restarts 2 s apart take 10 s, the edge of
          # systemd's default start limit (5 starts in 10 s,
          # DefaultStartLimitBurst and DefaultStartLimitIntervalSec), so a
          # crash loop keeps being retried rather than leaving it stopped.
          Restart = "always";
          RestartSec = 2;
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      wayland.windowManager.niri.settings._children = lib.mkAfter [
        {
          window-rule = {
            match._props."app-id" = "ssh-askpass";
            background-effect.blur = true;
            opacity = config.stylix.opacity.popups;
          };
        }
      ];
    };
}
