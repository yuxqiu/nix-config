{
  flake.modules.homeManager.pinta =
    { pkgs, ... }:
    let
      # Pinta's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "com.github.PintaProject.Pinta";
        rev = "1c7b07ddfee1b5771caf6331841147d70f03091c"; # follow:branch master
        hash = "sha256-OFLyoypEE0X2TBwX08WrcP/sbWXMI7WiSTYG8fcL5Cw=";
      };
    in
    {
      # Tool settings, window layout and the colour palette.
      persistence.directories = [ ".bwrapper/pinta/config/Pinta" ];

      programs.nix-bwrapper.apps.pinta = {
        package = pkgs.pinta;
        flathubManifest = "${flathubPackaging}/com.github.PintaProject.Pinta.yaml";
        permissions = [
          # Only downloading add-ins needs it.
          "--unshare=network"
          # Images come from the file chooser or as arguments, one by one.
          "--nofilesystem=xdg-desktop"
          "--nofilesystem=xdg-documents"
          "--nofilesystem=xdg-download"
          "--nofilesystem=xdg-pictures"
          "--nofilesystem=xdg-public-share"
          "--nofilesystem=xdg-templates"
          "--nofilesystem=/run/media"
        ];
      };
    };
}
