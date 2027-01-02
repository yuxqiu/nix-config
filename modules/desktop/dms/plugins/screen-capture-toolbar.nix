{
  flake.modules.homeManager.dms =
    { lib, pkgs, ... }:
    {
      programs.dank-material-shell.plugins.screenCaptureToolbar = {
        enable = true;
        settings = {
          saveToDisk = false;
          showNotify = false;
          showPointer = false;
          videoCustomPath = "~/Downloads";
        };
      };

      home.packages = with pkgs; [
        slurp
        grim
        satty
        wl-clipboard
        # Mutes the microphone and finds the audio sources. Only this program:
        # the whole package also brings PulseAudio's daemon and user units.
        (linkFarm "pactl" { "bin/pactl" = lib.getExe' pulseaudio "pactl"; })
      ];

      wayland.windowManager.niri.settings.binds."Mod+Shift+S" = {
        _props.hotkey-overlay-title = "Screen Capture";
        spawn = [
          "dms"
          "ipc"
          "call"
          "screenCaptureToolbar"
          "toggle"
        ];
      };
    };
}
