{ inputs, ... }:
{
  flake.modules.homeManager.folio =
    { pkgs, ... }:
    {
      # Highlights, notes, recent files, preferences, and Ask AI conversations.
      persistence.directories = [ ".config/Folio" ];

      home.packages = [ inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.folio ];

      xdg.mimeApps.associations.added = {
        "application/pdf" = [ "folio-pdf-reader.desktop" ];
      };
    };
}
