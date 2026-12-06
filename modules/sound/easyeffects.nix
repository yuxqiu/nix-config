{
  flake.modules.homeManager.easyeffects =
    { config, lib, ... }:
    {
      persistence.directories = [ ".local/share/easyeffects" ];
      services.easyeffects = {
        enable = true;
        preset = "noise-reduction";
        settings.StreamInputs.listenToMic = false;
        extraPresets = {
          "noise-reduction" = {
            input = {
              blocklist = [ ];
              "plugins_order" = [ "rnnoise#0" ];
              "rnnoise#0" = {
                bypass = false;
                "enable-vad" = false;
                "input-gain" = 0.0;
                "model-path" = "";
                "output-gain" = 0.0;
                release = 20.0;
                "vad-thres" = 50.0;
                wet = 0.0;
              };
            };
          };
        };
      };

      # Keep WirePlumber from switching Bluetooth headsets to the headset
      # profile, which conflicts with easyeffects:
      # https://github.com/wwmm/easyeffects/issues/4878 (open as of easyeffects
      # 8.3.3). WirePlumber loads fragments from
      # $XDG_CONFIG_HOME/wireplumber/wireplumber.conf.d after the system ones.
      warnings = lib.optional (lib.versionOlder "8.3.3" config.services.easyeffects.package.version) ''
        easyeffects.nix: easyeffects is now ${config.services.easyeffects.package.version}. If
        https://github.com/wwmm/easyeffects/issues/4878 is fixed in it, remove the
        bluetooth.autoswitch-to-headset-profile override and this warning;
        otherwise raise the version in this check.
      '';
      xdg.configFile."wireplumber/wireplumber.conf.d/bluetooth-profile.conf".text =
        "wireplumber.settings = " + builtins.toJSON { "bluetooth.autoswitch-to-headset-profile" = false; };
    };
}
