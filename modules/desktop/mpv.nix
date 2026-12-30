{
  flake.modules.homeManager.mpv =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # mpv's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "io.mpv.Mpv";
        rev = "894a5f02d19955a1c9a50bad1e68fa43b0b4d683"; # follow:branch master
        hash = "sha256-FmAn/L5PbWlRdBxe1ZtudaQXGLCbKAMb7+Bg6njeAYA=";
      };

      player = pkgs.mpv.override {
        # yt-dlp has no use without the network.
        youtubeSupport = false;
        # Media keys and the bar's player controls.
        scripts = [ pkgs.mpvScripts.mpris ];
      };
    in
    {
      # Playback positions saved on quitting with Shift+Q.
      persistence.directories = [ ".bwrapper/mpv/local/state/mpv" ];

      programs.nix-bwrapper.apps.mpv = {
        # The sandbox allows one desktop file, so umpv (one shared player window) is
        # left out.
        package = pkgs.symlinkJoin {
          pname = "mpv";
          inherit (player) version meta;
          paths = [ player ];
          postBuild = "rm $out/bin/umpv $out/share/applications/umpv.desktop";
        };
        flathubManifest = "${flathubPackaging}/io.mpv.Mpv.yaml";
        permissions = [
          # It plays local files.
          "--unshare=network"
          "--nodevice=all"
          "--device=dri"
          # Sound goes through PulseAudio; PipeWire's socket also gives access
          # to other programs' streams.
          "--nofilesystem=xdg-run/pipewire-0"
          "--no-talk-name=org.gnome.SessionManager"
          # Folders where it finds subtitles, cover art and playlists next to a
          # file. A file from elsewhere is shared alone.
          "--nofilesystem=host"
          "--nofilesystem=/tmp"
          "--nofilesystem=home/.var/app/io.mpv.Mpv/config/mpv/scripts"
          "--filesystem=xdg-download:ro"
          "--filesystem=xdg-music:ro"
          "--filesystem=xdg-videos:ro"
          # Screenshots.
          "--nofilesystem=xdg-pictures"
          "--filesystem=xdg-pictures/mpv:create"
        ];
        # The default folders for screenshots (the current one, or the desktop)
        # are not kept in the sandbox.
        bwrapper.app.runScript = "mpv ${lib.escapeShellArg "--screenshot-dir=${config.xdg.userDirs.pictures}/mpv"}";
      };
    };
}
