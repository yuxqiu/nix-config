# Math snippets for the installed languages that have math, added to
# LuaSnip, which parses their LSP snippet syntax.
{
  flake.modules.homeManager.nvim =
    { config, lib, ... }:
    let
      toLua = lib.generators.toLua { };
      # Neovim filetypes that differ from the dev.languages name.
      filetypes.latex = "tex";
      parseSnippet =
        name: snippet:
        "ls.parser.parse_snippet(${
          toLua {
            trig = snippet.prefix;
            inherit name;
            dscr = snippet.description;
          }
        }, ${toLua (lib.concatStringsSep "\n" snippet.body)})";
      addSnippets = lang: snippets: ''
        ls.add_snippets(${toLua (filetypes.${lang} or lang)}, {
          ${lib.concatStringsSep ",\n  " (lib.mapAttrsToList parseSnippet snippets)},
        })
      '';
    in
    {
      programs.nixvim.extraConfigLua = ''
        do
          local ls = require("luasnip")
          ${lib.concatStrings (
            lib.mapAttrsToList addSnippets (
              builtins.intersectAttrs config.dev.languages (import ../../snippets/_math.nix lib)
            )
          )}
        end
      '';
    };
}
