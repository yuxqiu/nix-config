{
  flake.modules.homeManager.nvim = {
    programs.nixvim.plugins.mini = {
      enable = true;
      modules.move = {
        mappings = {
          down = "<C-S-j>";
          up = "<C-S-k>";
          left = "<C-S-h>";
          right = "<C-S-l>";
          line_down = "<C-S-j>";
          line_up = "<C-S-k>";
          line_left = "<C-S-h>";
          line_right = "<C-S-l>";
        };
        options.reindent_linewise = true;
      };
      modules.surround = { };
      modules.ai = {
        # Uppercase second char for next/last, so the builtin text objects
        # keep their keys: incremental selection (an/in) and the whole
        # buffer / current line (al/il), which mini.ai falls back to.
        mappings.around_next = "aN";
        mappings.inside_next = "iN";
        mappings.around_last = "aL";
        mappings.inside_last = "iL";
        n_lines = 500;
      };
      modules.notify = { };
    };
  };
}
