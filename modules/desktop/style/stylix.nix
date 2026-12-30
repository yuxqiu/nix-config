{ inputs, ... }:

{
  flake-file.inputs.stylix = {
    url = "github:nix-community/stylix";
    # Only Stylix's GNOME Shell theme reads this input; that target is off
    # (below), so it is never fetched.
    inputs.gnome-shell.follows = "";
  };

  flake.modules.homeManager.stylix =
    { config, pkgs, ... }:
    {
      imports = [ inputs.stylix.homeModules.stylix ];

      # Popup opacity as a whole percentage, rounded to nearest, for configs
      # that take an integer percent (Firefox menu CSS, Kvantum).
      lib.style.popupOpacityPercent = builtins.floor (config.stylix.opacity.popups * 100 + 0.5);

      stylix = {
        enable = true;
        base16Scheme = "${pkgs.base16-schemes}/share/themes/catppuccin-mocha.yaml";
        polarity = "dark";

        # No GNOME Shell runs here. The gnome-shell flake input this target
        # builds its theme from is not fetched (above).
        targets.gnome.enable = false;

        # This target patches the gtksourceview packages, so everything that
        # depends on them (Inkscape, GNOME Calculator) misses cache.nixos.org
        # and compiles locally.
        targets.gtksourceview.enable = false;

        fonts = {
          sansSerif = {
            package = pkgs.fira;
            name = "Fira Sans";
          };

          serif = {
            package = pkgs.fira;
            name = "Fira Sans";
          };

          monospace = {
            package = pkgs.nerd-fonts.fira-code;
            name = "FiraCode Nerd Font Mono";
          };

          emoji = {
            package = pkgs.noto-fonts-color-emoji;
            name = "Noto Color Emoji";
          };
        };

        opacity = {
          desktop = 0.8;
          applications = 1.0;
          terminal = 0.8;
          popups = 0.8;
        };

        icons = {
          enable = true;
          package = pkgs.adwaita-icon-theme;
          light = "Adwaita";
          dark = "Adwaita";
        };

        cursor = {
          name = "Adwaita";
          package = pkgs.adwaita-icon-theme;
          size = 24;
        };
      };
    };
}
