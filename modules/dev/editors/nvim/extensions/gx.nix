{
  flake.modules.homeManager.nvim = {
    programs.nixvim.keymaps = [
      {
        mode = [
          "n"
          "x"
        ];
        key = "gx";
        action = "<cmd>Browse<CR>";
        options.desc = "Open link, or search for the word";
      }
    ];

    programs.nixvim.plugins.gx = {
      enable = true;
      settings = {
        handlers = {
          plugin = true;
          github = true;
          brewfile = true;
          package_json = true;
          search = true;
          go = true;
        };
        handler_options = {
          search_engine = "https://www.google.com/search?q=";
        };
      };
    };
  };
}
