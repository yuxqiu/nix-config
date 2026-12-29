{
  flake.modules.homeManager.video-trimmer =
    { pkgs, ... }:
    let
      # Video Trimmer's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.gnome.gitlab.YaLTeR.VideoTrimmer";
        rev = "6337df45b4b0a12d9b4a314d3523678c08741bce"; # follow:branch master
        hash = "sha256-z1a1VZXYSfeTACB2Il+PMJWZUq4suOjWQt6JF4+/Q1c=";
      };
    in
    {
      programs.nix-bwrapper.apps.video-trimmer = {
        package = pkgs.video-trimmer;
        flathubManifest = "${flathubPackaging}/org.gnome.gitlab.YaLTeR.VideoTrimmer.yml";
        # To preview 10-bit H.264 and H.265 (HDR recordings): the package has
        # software decoders for 8-bit only.
        bwrapper.app.addPkgs = [ pkgs.gst_all_1.gst-libav ];
      };
    };
}
