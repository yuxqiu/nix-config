{
  flake.modules.homeManager.libreoffice =
    { lib, pkgs, ... }:
    let
      # LibreOffice's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.libreoffice.LibreOffice";
        rev = "4bd4e40332bdce10f0b44645b42fc312c152458b"; # follow:branch master
        hash = "sha256-ZMfCgrOl0Q+uUGCxR4gCyY8PdBeB4AwWFsBvetb6bOA=";
      };
    in
    {
      # Settings, templates, macros, own dictionaries and recovered documents.
      persistence.directories = [ ".bwrapper/libreoffice/config/libreoffice" ];

      programs.nix-bwrapper.apps.libreoffice = {
        package = pkgs.libreoffice;
        flathubManifest = "${flathubPackaging}/org.libreoffice.LibreOffice.json";
        readOnlyHome = true;
        shareFolderOfOpenedFile = true;
        permissions = [
          "--unshare=network"
          # Printing goes only through CUPS, not the Print portal: export to PDF
          # and print that elsewhere.
          "--nosocket=cups"
          "--nofilesystem=host"
          # Its file dialog is GTK's own, not the portal's, so it opens and saves
          # only in the folder of an opened file and in those granted here: the
          # ones kept across reboots.
          "--filesystem=xdg-desktop"
          "--filesystem=xdg-documents"
          "--filesystem=xdg-download"
          "--filesystem=xdg-pictures"
          "--filesystem=xdg-videos"
          # Used only with LIBO_FLATPAK set. Without it, a second launch hands its
          # documents to the running instance through a socket in /tmp.
          "--no-talk-name=org.libreoffice.LibreOfficeIpc0"
        ];
        bwrapper = {
          app = {
            # There is one desktop file per program, renamed below.
            renameDesktopFile = lib.mkForce false;
            # nixpkgs' LibreOffice comes without dictionaries.
            env.DICPATH = "${pkgs.hunspellDicts.en_US}/share/hunspell:${pkgs.hyphenDicts.en_US}/share/hyphen";
          };
          # The names Flathub gives them: the app ID, alone for the start centre.
          fhsenv.extraInstallCmds = lib.mkAfter ''
            for file in $out/share/applications/*.desktop; do
              mv "$file" "$out/share/applications/org.libreoffice.LibreOffice.$(basename "$file")"
            done
            mv $out/share/applications/org.libreoffice.LibreOffice{.startcenter,}.desktop
          '';
        };
      };
    };
}
