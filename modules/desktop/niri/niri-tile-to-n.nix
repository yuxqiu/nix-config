{ inputs, ... }:
{
  flake.modules.homeManager.niri =
    { lib, pkgs, ... }:
    let
      niri-tile-to-n = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.niri-tile-to-n;

      # tilemod reads niri's outputs at startup and on ConfigLoaded only, then
      # looks up each workspace's output with this unguarded index, which
      # raises KeyError for a monitor plugged in later.
      staleOutputLookup = ''all_monitor_dict[curr_wspace_dict["output"]]'';
    in
    {
      warnings =
        lib.optional
          (!lib.hasInfix staleOutputLookup (builtins.readFile "${niri-tile-to-n.src}/niri_tilemod.py"))
          ''
            niri-tile-to-n.nix: niri_tilemod.py no longer contains ${staleOutputLookup}.
            If it now handles monitor hotplug, replace systemd.user.services.niri-tile-to-n
            with a spawn-at-startup entry (as in niri-sidebar.nix) and remove
            staleOutputLookup and this warning.
          '';

      # Run as a systemd service instead of spawn-at-startup so it restarts
      # when tilemod crashes on monitor hotplug (staleOutputLookup above).
      # On restart it re-requests Outputs and picks up the new monitor state.
      systemd.user.services.niri-tile-to-n = {
        Unit = {
          Description = "Niri auto-tiler (tilemod)";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = "${niri-tile-to-n}/bin/niri-tile-to-n";
          Restart = "on-failure";
          # 5 restarts 2 s apart take 10 s, the edge of systemd's default
          # start limit (5 starts in 10 s, DefaultStartLimitBurst and
          # DefaultStartLimitIntervalSec), so a burst of hotplug crashes is
          # retried rather than leaving the service stopped.
          RestartSec = 2;
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
}
