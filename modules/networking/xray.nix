# Xray with its config from the sops secret `xray.json`, restarted when the
# secret changes. Hosts add their own ordering and settings to the unit.
{
  flake.modules.nixos.xray =
    { config, ... }:
    {
      sops.secrets."xray.json".restartUnits = [ "xray.service" ];
      services.xray = {
        enable = true;
        settingsFile = config.sops.secrets."xray.json".path;
      };
    };
}
