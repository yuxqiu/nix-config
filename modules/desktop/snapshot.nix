{ inputs, ... }:
{
  flake.modules.homeManager.snapshot =
    { pkgs, ... }:
    let
      # Snapshot's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.gnome.Snapshot";
        rev = "c6afae56fc88c9a400bf181429fdde556f4dd5e7"; # follow:branch master
        hash = "sha256-q8oLdLjMyYXExfLiqPjbpQnSVNJ70wbAS8t2bM2ubXA=";
      };
    in
    {
      programs.nix-bwrapper.apps.snapshot = {
        package = pkgs.snapshot;
        # The camera needs no device: it comes through the Camera portal, as a
        # PipeWire connection.
        flathubManifest = "${flathubPackaging}/org.gnome.Snapshot.json";
        bwrapper.app.addPkgs = [
          # Confines each image decoder of the image library (glycin).
          inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.flatpak-spawn-landlock
        ];
      };
    };
}
