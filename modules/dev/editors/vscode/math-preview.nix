# Live preview of the math under the cursor. ultra-math-preview activates
# on LaTeX and Markdown buffers only; hscopes-booster is its required
# dependency.
{
  flake.modules.homeManager.vscode =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    lib.mkIf (config.dev.languages ? latex || config.dev.languages ? markdown) {
      programs.vscode.profiles.default = {
        extensions = with pkgs.vscode-marketplace; [
          yfzhao.hscopes-booster
          yfzhao.ultra-math-preview
        ];

        userSettings = {
          "umath.preview.EnableCursor" = false;
          "umath.preview.renderer" = "katex";
          "umath.preview.AutoAdjustPreviewPosition" = false;
        };
      };
    };
}
