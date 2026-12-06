{
  flake.modules.homeManager.vscode =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    lib.mkIf (config.dev.languages ? markdown) {
      programs.vscode.profiles.default = {
        extensions = with pkgs.vscode-marketplace; [
          bierner.markdown-mermaid
          foam.foam-vscode
          robole.markdown-shortcuts
          yzhang.markdown-all-in-one
        ];

        userSettings = {
          "markdown.extension.list.indentationSize" = "inherit";
          "markdown.extension.print.theme" = "dark";
          "markdown.updateLinksOnFileMove.enabled" = "prompt";
        };
      };
    };
}
