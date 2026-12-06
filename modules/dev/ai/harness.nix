{
  flake.modules.homeManager.harness =
    { pkgs, ... }:
    {
      home.packages = with pkgs; [
        # Core CLI utilities
        ripgrep
        gh
        jq
        git
        gnumake
        nodejs
        tmux
        xxd

        # PDF tools
        poppler-utils
        ocrmypdf
        tesseract
      ];
    };
}
