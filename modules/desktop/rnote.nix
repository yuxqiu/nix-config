{
  flake.modules.homeManager.rnote =
    { pkgs, ... }:
    let
      # Rnote's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "com.github.flxzt.rnote";
        rev = "b9dfdc45ddc96ab268b37ebcffd5e37bd7b014bb"; # follow:branch master
        hash = "sha256-T8sUhFSxX6FDEpKAs0rJlnM4926o06Jm+1AfAWun9TU=";
      };
    in
    {
      # Settings: the workspace list, pens and colours.
      persistence.directories = [ ".bwrapper/rnote/config/glib-2.0/settings" ];

      programs.nix-bwrapper.apps.rnote = {
        package = pkgs.rnote;
        flathubManifest = "${flathubPackaging}/com.github.flxzt.rnote.yaml";
        # Documents stays, for the workspace browser. Other files come from the
        # file chooser or as arguments, one by one.
        permissions = [
          "--nofilesystem=xdg-pictures"
          "--nofilesystem=xdg-desktop"
          # Only pen sounds, off by default, need it; it also gives the microphone.
          "--nosocket=pulseaudio"
        ];
      };
    };
}
