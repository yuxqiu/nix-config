{ inputs, ... }:
{
  # Sandboxed: opens documents from anywhere.
  flake.modules.homeManager.folio =
    { lib, pkgs, ... }:
    {
      # Highlights, notes, signatures, recent files (whole copies) and preferences.
      persistence.directories = [
        {
          directory = ".bwrapper/folio/config/Folio";
          mode = "0700";
        }
      ];

      programs.nix-bwrapper.apps.folio = {
        package = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.folio;
        # Not on Flathub.
        flathubManifest = null;
        permissions = [
          "--socket=wayland"
          "--device=dri"
          # No network, so Ask AI, opening a link as a PDF, and downloading more
          # scan languages don't work.
        ];
        bwrapper = {
          # `appId` in its package.json.
          app.id = "app.folio.reader";
          fhsenv = {
            # For Chromium's own process sandbox.
            opts.allowNestedUserNamespaces = true;
            # Electron gives its windows the app ID from `desktopName` in
            # package.json; this line ties them to the desktop file.
            extraInstallCmds = lib.mkAfter ''
              sed -i 's/^StartupWMClass=.*/StartupWMClass=folio-pdf-reader/' $out/share/applications/*.desktop
              # Not Word files: it saves the converted PDF next to the original, which
              # is lost for a file shared through the document portal.
              sed -i 's/^MimeType=.*/MimeType=application\/pdf;/' $out/share/applications/*.desktop
            '';
          };
        };
      };

      xdg.mimeApps.associations.added = {
        "application/pdf" = [ "app.folio.reader.desktop" ];
      };
    };
}
