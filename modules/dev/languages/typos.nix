{
  flake.modules.homeManager.typos =
    { pkgs, ... }:
    {
      dev.languages.typos = {
        packages = with pkgs; [
          typos
          typos-lsp
        ];
      };
    };
}
