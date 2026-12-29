{ inputs, ... }:
{
  flake.modules.homeManager.loupe =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # Loupe's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.gnome.Loupe";
        rev = "66d1f0be833da4d8d974eb8f211886bdb2b7359a"; # follow:branch master
        hash = "sha256-TbqELdiCVrd5CYLDdV7MkvJgbQA/DxrGYH3GjtTO/1c=";
      };
    in
    {
      programs.nix-bwrapper.apps.loupe = {
        package = pkgs.loupe;
        flathubManifest = "${flathubPackaging}/org.gnome.Loupe.yml";
        shareFolderOfOpenedFile = true;
        permissions = [
          "--nofilesystem=host"
          # Flathub grants every folder. These are the ones kept across reboots, to
          # browse to the next image, trash and overwrite.
          "--filesystem=xdg-desktop"
          "--filesystem=xdg-documents"
          "--filesystem=xdg-download"
          "--filesystem=xdg-pictures"
          "--filesystem=xdg-videos"
        ];
        bwrapper.app.addPkgs = [
          # Confines each image decoder of the image library (glycin).
          inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.flatpak-spawn-landlock
        ];
      };

      xdg.mimeApps.defaultApplications = {
        "image/jpeg" = [ "org.gnome.Loupe.desktop" ];
        "image/png" = [ "org.gnome.Loupe.desktop" ];
        "image/gif" = [ "org.gnome.Loupe.desktop" ];
        "image/webp" = [ "org.gnome.Loupe.desktop" ];
        "image/bmp" = [ "org.gnome.Loupe.desktop" ];
        "image/tiff" = [ "org.gnome.Loupe.desktop" ];
        "image/svg+xml" = [ "org.gnome.Loupe.desktop" ];
      };

      wayland.windowManager.niri.settings._children = lib.mkAfter [
        {
          window-rule = {
            match._props."app-id" = "^org\\.gnome\\.Loupe$";
            popups = config.lib.gtk.libadwaitaPopups;
          };
        }
      ];
    };
}
