{
  flake.modules.homeManager.gnome-calculator =
    { pkgs, ... }:
    let
      # Calculator's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.gnome.Calculator";
        rev = "6d83df014422a3f7a79551b9c35f5262671f2ee3"; # follow:branch master
        hash = "sha256-yrkfVaddifDUpNmoYlt2+jCtBdaKiNWRqIkrC5SDLYE=";
      };
    in
    {
      programs.nix-bwrapper.apps.gnome-calculator = {
        package = pkgs.gnome-calculator;
        flathubManifest = "${flathubPackaging}/org.gnome.Calculator.json";
        # Only currency rates need it.
        permissions = [ "--unshare=network" ];
      };
    };
}
