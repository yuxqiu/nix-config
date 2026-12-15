{
  flake.modules.homeManager.nvim = {
    # Folds come from the buffer's treesitter tree where its language has a
    # parser, else from indentation. Folds nested deeper than foldlevel start
    # closed; 99 is deeper than any real file, so all start open.
    programs.nixvim.opts = {
      foldmethod = "indent";
      foldlevel = 99;
      foldcolumn = "1";
    };

    # A closed fold shows its first line in that line's treesitter colours on
    # the Folded background, then a " ⋯ " badge in the reverse of Folded's
    # colours, with no fill after it.
    programs.nixvim.extraConfigLua = ''
      do
        local function set_badge_hl()
          local folded = vim.api.nvim_get_hl(0, { name = "Folded", link = false })
          local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
          vim.api.nvim_set_hl(0, "FoldedBadge", { fg = normal.bg, bg = folded.fg })
        end
        set_badge_hl()
        vim.api.nvim_create_autocmd("ColorScheme", { callback = set_badge_hl })

        vim.opt.fillchars:append({ fold = " " })

        -- A list result is drawn as overlay virtual text (:help fold-foldtext).
        vim.o.foldtext = function()
          local row = vim.v.foldstart - 1
          local line = vim.fn.getline(vim.v.foldstart)
          -- Highlight groups for each byte, combined in capture order as the
          -- treesitter highlighter combines them (a later group's attributes
          -- win). Captures starting with "_" are query helpers, not highlights.
          local groups = {}
          for i = 1, #line do
            groups[i] = { "Folded" }
          end
          for _, c in ipairs(vim.treesitter.get_captures(0, row)) do
            if not c.capture:find("^_") then
              local first = c.row < row and 0 or c.col
              local last = c.end_row > row and #line or c.end_col
              for i = first + 1, last do
                table.insert(groups[i], "@" .. c.capture .. "." .. c.lang)
              end
            end
          end
          local tab = string.rep(" ", vim.bo.tabstop)
          local chunks, prev_key = {}, nil
          for i = 1, #line do
            local text = line:sub(i, i) == "\t" and tab or line:sub(i, i)
            local key = table.concat(groups[i], ",")
            if key == prev_key then
              chunks[#chunks][1] = chunks[#chunks][1] .. text
            else
              chunks[#chunks + 1] = { text, groups[i] }
            end
            prev_key = key
          end
          chunks[#chunks + 1] = { " ⋯ ", "FoldedBadge" }
          return chunks
        end
      end
    '';

    # Window-local values set with vim.wo[win][0] belong to this buffer in
    # this window; other buffers keep the global "indent".
    programs.nixvim.autoCmd = [
      {
        event = [
          "FileType"
          "BufWinEnter"
        ];
        callback.__raw = ''
          function(ev)
            if vim.treesitter.get_parser(ev.buf, nil, { error = false }) == nil then
              return
            end
            for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
              vim.wo[win][0].foldmethod = "expr"
              vim.wo[win][0].foldexpr = vim.treesitter.foldexpr
            end
          end
        '';
      }
    ];

    programs.nixvim.keymaps = [
      {
        mode = "n";
        key = "zp";
        action.__raw = ''
          function()
            local first = vim.fn.foldclosed(".")
            if first == -1 then
              vim.lsp.buf.hover()
              return
            end
            local lines = vim.api.nvim_buf_get_lines(0, first - 1, vim.fn.foldclosedend("."), false)
            local lang = vim.treesitter.language.get_lang(vim.bo.filetype)
            local has_parser = vim.treesitter.get_parser(0, nil, { error = false }) ~= nil
            -- A second zp moves into the float (focus_id), as with hover.
            local buf = vim.lsp.util.open_floating_preview(lines, has_parser and "" or vim.bo.filetype, {
              focus_id = "fold-peek",
              max_height = math.floor(vim.o.lines / 2),
            })
            if has_parser then
              vim.treesitter.start(buf, lang)
            end
          end
        '';
        options.desc = "Peek folded lines, else hover";
      }
    ];
  };
}
