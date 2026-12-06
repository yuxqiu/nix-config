{
  flake.modules.homeManager.markdown =
    { pkgs, ... }:
    {
      dev.languages.markdown = {
        packages = with pkgs; [
          markdown-oxide
          pandoc
        ];
      };
    };
}
