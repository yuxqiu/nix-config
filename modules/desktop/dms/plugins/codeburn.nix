{
  inputs,
  ...
}:
{
  flake.modules.homeManager.dms =
    { pkgs, ... }:
    let
      codeburn = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.codeburn;
    in
    {
      # codeburn's parsed-session cache. Rebuilding it takes longer than the
      # plugin's 15 s CLI timeout (measured 17 s and 2.6 GB with ~330
      # sessions), so without it every refresh after a boot is killed before
      # the cache is written and starts over. Kept as a directory: entries are
      # written to temp files and renamed into place.
      persistence.directories = [ ".cache/codeburn" ];
      programs.dank-material-shell.plugins.codeburn = {
        enable = true;
        settings = {
          compactMode = true;
          # Seconds between refreshes; each runs the CLI once per bar. 300 is
          # the plugin's maximum (CodeBurnWidget.qml clamps to 5..300).
          refreshInterval = 300;
        };
      };

      # The plugin's provider scripts run `codeburn` and `jq` from PATH. The
      # DMS user service gets the Home Manager profile
      # (/etc/profiles/per-user/$USER/bin) on its PATH through NixOS's
      # /etc/environment.d/50-systemd-path.conf.
      home.packages = [
        codeburn
        pkgs.jq
      ];
    };
}
