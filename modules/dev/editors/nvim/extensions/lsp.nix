{
  flake.modules.homeManager.nvim = {
    programs.nixvim = {
      plugins.fastaction.enable = true;

      extraConfigLua = ''
        -- LSP logging off by default; toggle with glL when investigating.
        vim.lsp.log.set_level("off")

        -- Let <Esc> close the hover float (built-in only maps "q").
        do
          local orig_open_floating_preview = vim.lsp.util.open_floating_preview
          vim.lsp.util.open_floating_preview = function(contents, syntax, opts)
            local bufnr, winnr = orig_open_floating_preview(contents, syntax, opts)
            if opts and opts.focus_id == "textDocument/hover" then
              vim.keymap.set("n", "<Esc>", "<cmd>bdelete<CR>", { buffer = bufnr, silent = true, nowait = true })
            end
            return bufnr, winnr
          end
        end

        vim.lsp.handlers["workspace/executeCommand"] = function(err, result, ctx, config)
          if err then
            _G.open_result_split("Code Lens Error", err.message or tostring(err))
            return
          end
          -- The result may be any JSON value, and null arrives as vim.NIL.
          if not result or result == vim.NIL or (type(result) == "table" and vim.tbl_isempty(result)) then
            return
          end
          _G.open_result_split(nil, vim.inspect(result))
        end
      '';

      keymaps = [
        {
          mode = "n";
          key = "<C-.>";
          action.__raw = ''require("fastaction").code_action'';
          options.desc = "Code Action";
        }
        {
          mode = "n";
          key = "gla";
          action.__raw = ''require("fastaction").code_action'';
          options.desc = "Code Action";
        }
        {
          mode = "n";
          key = "glL";
          action.__raw = ''
            function()
              local off = vim.log.levels.OFF
              if vim.lsp.log.get_level() == off then
                vim.lsp.log.set_level(vim.log.levels.DEBUG)
                vim.notify("LSP log level: debug", vim.log.levels.INFO)
              else
                vim.lsp.log.set_level(off)
                vim.notify("LSP log level: off", vim.log.levels.INFO)
              end
            end
          '';
          options.desc = "Toggle LSP log level (off/debug)";
        }
        {
          mode = "n";
          key = "glS";
          action = "<cmd>lsp restart<CR>";
          options.desc = "Restart LSP server";
        }
      ];

      plugins.lsp = {
        enable = true;
        inlayHints = true;

        onAttach = ''
          if client.server_capabilities.codeLensProvider then
            vim.lsp.codelens.enable(true, { bufnr = bufnr })
          end
        '';

        keymaps = {
          silent = true;
          lspBuf = {
            gld = "definition";
            gli = "implementation";
            gly = "type_definition";
            glD = "declaration";
            glh = "hover";
            gls = "signature_help";
            glR = "rename";
          };
          extra = [
            {
              key = "<C-j>";
              action.__raw = "function() vim.diagnostic.jump({ count = 1, float = true }) end";
              options.desc = "Next diagnostic";
            }
            {
              key = "<C-k>";
              action.__raw = "function() vim.diagnostic.jump({ count = -1, float = true }) end";
              options.desc = "Previous diagnostic";
            }
            {
              key = "glr";
              action.__raw = "require('telescope.builtin').lsp_references";
              options.desc = "References";
            }
            {
              key = "glx";
              action = "<cmd>lua vim.lsp.codelens.run()<CR>";
              options.desc = "Run Codelens";
            }
            {
              key = "<2-LeftMouse>";
              action.__raw = ''
                function()
                  -- The first click of a double-click has moved the cursor
                  -- to the clicked line. Lens ranges are 0-based.
                  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
                  local on_row = vim.iter(vim.lsp.codelens.get({ bufnr = 0 })):any(function(item)
                    return item.lens.range.start.line == row
                  end)
                  if on_row then
                    vim.lsp.codelens.run()
                  else
                    vim.api.nvim_feedkeys(vim.keycode("<2-LeftMouse>"), "n", false)
                  end
                end
              '';
              options.desc = "Click code lens or default double-click";
            }
          ];
        };
      };

      diagnostic.settings = {
        virtual_text = false;
        virtual_lines.current_line = true;
        severity_sort = true;
        underline = true;
        signs = true;
        float = {
          source = "always";
        };
      };
    };
  };
}
