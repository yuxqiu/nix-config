{
  flake.modules.homeManager.inkscape =
    { pkgs, ... }:
    let
      # Inkscape's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.inkscape.Inkscape";
        rev = "eb9a012e466b2bccea8a01aabb0b2a7ce25788c0"; # follow:branch master
        hash = "sha256-IArbbpTz/x/zyVFBl2D9Hv7OoeFqHd3RzsAPqm4fBV0=";
      };
    in
    {
      # Preferences and the owner's extensions, templates and palettes.
      persistence.directories = [ ".bwrapper/inkscape/config/inkscape" ];

      programs.nix-bwrapper.apps.inkscape = {
        package = pkgs.inkscape;
        flathubManifest = "${flathubPackaging}/org.inkscape.Inkscape.json";
        readOnlyHome = true;
        shareFolderOfOpenedFile = true;
        permissions = [
          "--unshare=network"
          # Inkscape's file dialogs are not the portal's (only its Snap build
          # uses those), so it opens and saves only in folders it sees: that of an
          # opened file and these, the ones kept across reboots. Images an SVG
          # links to must be in them too.
          "--nofilesystem=host"
          "--filesystem=xdg-desktop"
          "--filesystem=xdg-documents"
          "--filesystem=xdg-download"
          "--filesystem=xdg-pictures"
          "--filesystem=xdg-videos"
          # Every sandbox has these settings, read-only.
          "--nofilesystem=xdg-config/gtk-3.0"
        ];
      };
    };
}
