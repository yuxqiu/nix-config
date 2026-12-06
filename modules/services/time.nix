{
  flake.modules.nixos.time =
    {
      pkgs,
      lib,
      config,
      ...
    }:
    {
      # Off for privacy: no automatic NTP traffic. Time is synced by hand
      # with sync-time.
      services.timesyncd.enable = false;

      environment.systemPackages = [
        (pkgs.writeShellApplication {
          name = "sync-time";
          runtimeInputs = with pkgs; [ ntp ];
          text = ''
            exec sntp -S ${lib.escapeShellArgs config.networking.timeServers} "$@"
          '';
        })
      ];
    };
}
