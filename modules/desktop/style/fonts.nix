{
  flake.modules.homeManager.fonts = {
    fonts.fontconfig = {
      enable = true;
      antialiasing = true;
      hinting = "slight";
      subpixelRendering = "none";

      defaultFonts = {
        sansSerif = [
          "Noto Sans CJK SC"
          "DejaVu Sans"
        ];
        serif = [
          "Noto Serif CJK SC"
          "DejaVu Serif"
        ];
        monospace = [
          "DejaVu Sans Mono"
          "Noto Sans Mono CJK SC"
        ];
        # emoji: stylix sets [ "Noto Color Emoji" ]; the list isn't deduplicated.
      };
    };
  };
}
