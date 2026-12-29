{
  # Captions speech from desktop audio. The speech model is in the package.
  flake.modules.homeManager.livecaptions =
    { pkgs, ... }:
    let
      # Live Captions' Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "net.sapples.LiveCaptions";
        rev = "189aa2f7bc96c2e6072301d0614f783999549359"; # follow:branch master
        hash = "sha256-O2C8QBZsxOuIyKlLgPB4BJFhHo717nBalMYX4lRIWFs=";
      };
    in
    {
      # Settings, and the speed test the app otherwise repeats before captioning.
      # The transcripts (`local/share`) are not kept: the app saves everything it
      # hears by default.
      persistence.directories = [ ".bwrapper/livecaptions/config/glib-2.0/settings" ];

      programs.nix-bwrapper.apps.livecaptions = {
        package = pkgs.livecaptions;
        flathubManifest = "${flathubPackaging}/net.sapples.LiveCaptions.json";
      };
    };
}
