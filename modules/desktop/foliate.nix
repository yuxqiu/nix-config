{
  flake.modules.homeManager.foliate =
    { pkgs, ... }:
    let
      # Foliate's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "com.github.johnfactotum.Foliate";
        rev = "4825697db4a3ea4d37b3db056fd641a574e81d86"; # follow:branch master
        hash = "sha256-HYZ8eITeXXAiAoXb9KTwFHx+HF9bhRyQ9H8EKPdFnXA=";
      };
    in
    {
      persistence.directories = [
        # Reading positions, bookmarks and annotations, one file per book.
        ".bwrapper/foliate/local/share/com.github.johnfactotum.Foliate"
        # Settings.
        ".bwrapper/foliate/config/glib-2.0/settings"
      ];

      # WebKit takes this sandbox for Flatpak, and without flatpak-spawn it runs
      # the process that renders books without a sandbox of its own: a malicious
      # book that breaks out of WebKit reaches everything granted here.
      programs.nix-bwrapper.apps.foliate = {
        package = pkgs.foliate;
        flathubManifest = "${flathubPackaging}/com.github.johnfactotum.Foliate.json";
        permissions = [
          "--unshare=network"
          # nixpkgs' Foliate has no GStreamer plugins to play a book's audio.
          "--nosocket=pulseaudio"
          # For reading aloud; the speech service is off (accessibility.nix).
          "--nofilesystem=xdg-run/speech-dispatcher"
        ];
      };
    };
}
