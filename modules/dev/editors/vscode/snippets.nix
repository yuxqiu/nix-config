# Math snippets for the installed languages that have math, plus
# keybindings that insert them (ctrl+m ctrl+m inline, ctrl+shift+m display).
# VS Code language ids equal the dev.languages names.
{
  flake.modules.homeManager.vscode =
    { config, lib, ... }:
    let
      mathSnippets = builtins.intersectAttrs config.dev.languages (import ../../snippets/_math.nix lib);
      # Key chord for each snippet, by its prefix.
      keyOfPrefix = {
        im = "ctrl+m ctrl+m";
        dm = "ctrl+shift+m";
      };
      insertSnippet = languageId: name: snippet: {
        key = keyOfPrefix.${snippet.prefix};
        command = "editor.action.insertSnippet";
        args = { inherit name; };
        when = "editorTextFocus && !editorReadonly && editorLangId == '${languageId}'";
      };
    in
    {
      programs.vscode.profiles.default = {
        keybindings = lib.concatLists (
          lib.mapAttrsToList (languageId: lib.mapAttrsToList (insertSnippet languageId)) mathSnippets
        );
        languageSnippets = mathSnippets;
      };
    };
}
