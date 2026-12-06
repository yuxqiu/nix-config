# Math snippets for the installed languages that have math. Zed's snippet
# file names equal the dev.languages names.
{
  flake.modules.homeManager.zed =
    { config, lib, ... }:
    {
      xdg.configFile = lib.mapAttrs' (
        lang: snippets:
        lib.nameValuePair "zed/snippets/${lang}.json" {
          text = builtins.toJSON snippets;
        }
      ) (builtins.intersectAttrs config.dev.languages (import ../../snippets/_math.nix lib));
    };
}
