{
  # Sandboxed: it runs plugins and shows media and web pages from elsewhere. OBS
  # turns off Chromium's own sandbox for its browser sources (obs-browser-plugin.cpp).
  flake.modules.homeManager.obs =
    { config, pkgs, ... }:
    let
      # OBS's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "com.obsproject.Studio";
        rev = "ef97b9e6f0f70060c5cae317664bdb46c2d088bf"; # follow:branch master
        hash = "sha256-ZPmwtay26HaKn4YI62lp6I/t0eBveamTkRWolhCvN6s=";
      };

      obsWithPlugins = pkgs.wrapOBS {
        plugins = [ pkgs.obs-studio-plugins.droidcam-obs ];
      };
    in
    {
      programs.nix-bwrapper.apps.obs = {
        package = obsWithPlugins;
        flathubManifest = "${flathubPackaging}/com.obsproject.Studio.json";
        permissions = [
          "--nodevice=all"
          "--device=dri"
          "--device=camera"
          "--nofilesystem=host"
          # Every stream of every app; the ScreenCast portal hands OBS a
          # connection to the chosen screen or window instead.
          "--nofilesystem=xdg-run/pipewire-0"
          "--filesystem=xdg-videos"
          # Runs commands outside the sandbox.
          "--no-talk-name=org.freedesktop.Flatpak"
          # OBS keeps the screen on through the Inhibit portal.
          "--no-talk-name=org.freedesktop.ScreenSaver"
          "--no-talk-name=org.freedesktop.PowerManagement.Inhibit"
          "--no-talk-name=org.gnome.SessionManager"
          "--no-talk-name=org.mate.SessionManager"
          # Qt registers the tray icon without owning a name.
          "--no-talk-name=org.kde.StatusNotifierItem-2-2"
          # Finds NDI sources, which need a plugin.
          "--system-no-talk-name=org.freedesktop.Avahi"
        ];
        bwrapper.app.env = {
          # OBS records to $HOME unless a profile says otherwise. The sandbox's
          # own home is in memory, so a recording there would be lost on exit.
          HOME = config.xdg.userDirs.videos;
          XDG_CONFIG_HOME = "$HOME/.config";
          XDG_DATA_HOME = "$HOME/.local/share";
          XDG_STATE_HOME = "$HOME/.local/state";
          XDG_CACHE_HOME = "$HOME/.cache";
        };
      };
    };
}
