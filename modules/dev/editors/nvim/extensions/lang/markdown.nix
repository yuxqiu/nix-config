{ inputs, ... }:
{
  flake.modules.homeManager.nvim =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    let
      vellum = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.vellum-nvim;
    in
    lib.mkIf (config.dev.languages ? markdown) {
      programs.nixvim.extraPlugins = [ vellum ];

      programs.nixvim.extraConfigLua = ''
        require("vellum").setup({})
        vim.keymap.set("n", "<leader>up", "<cmd>Vellum<cr>", { desc = "Toggle markdown preview" })
      '';

      programs.nixvim.autoCmd = [
        {
          event = [ "FileType" ];
          pattern = [ "markdown" ];
          callback.__raw = ''
            function()
              vim.opt_local.wrap = true
              vim.opt_local.linebreak = true
            end
          '';
        }
      ];

      programs.nixvim.plugins.lsp.servers.markdown_oxide.enable = true;
      programs.nixvim.plugins.treesitter.grammarPackages = with pkgs.vimPlugins.nvim-treesitter-parsers; [
        markdown
        markdown_inline
      ];
    };
}
