{
  flake.modules.homeManager.nvim = {
    # Recent projects: directories nvim was opened in, picked with <C-o>.
    programs.nixvim = {
      extraConfigLua = ''
        -- Project tracking: record directories opened with nvim (no file args)
        local _project_file = vim.fn.stdpath("data") .. "/nvim-projects"
        local function _project_lines()
          local f = io.open(_project_file, "r")
          if not f then return function() end end
          return f:lines()
        end
        local function _project_add(dir)
          -- isdirectory returns 0 or 1, and 0 is true in Lua.
          if not dir or dir == "" or vim.fn.isdirectory(dir) == 0 then return end
          dir = vim.fn.fnamemodify(dir, ":p:h")
          -- /tmp is scratch space, not a project.
          if dir == "/tmp" then return end
          local seen = {}
          for line in _project_lines() do
            seen[line] = true
          end
          if seen[dir] then return end
          local f = io.open(_project_file, "a")
          if f then
            f:write(dir .. "\n")
            f:close()
          end
        end
        if vim.fn.argc(-1) == 0 then
          _project_add(vim.fn.getcwd())
        end

        vim.keymap.set("n", "<C-o>", function()
          require('lz.n').trigger_load('telescope.nvim')
          local pickers = require("telescope.pickers")
          local finders = require("telescope.finders")
          local conf = require("telescope.config").values
          local actions = require("telescope.actions")
          local action_state = require("telescope.actions.state")
          local dirs = {}
          local seen = {}
          for line in _project_lines() do
            if vim.fn.isdirectory(line) == 1 and not seen[line] then
              seen[line] = true
              dirs[#dirs + 1] = line
            end
          end
          pickers.new({}, {
            prompt_title = "Recent Projects",
            finder = finders.new_table({ results = dirs }),
            sorter = conf.generic_sorter({}),
            attach_mappings = function(bufnr, map)
              actions.select_default:replace(function()
                local entry = action_state.get_selected_entry()
                if not entry then return end
                local dir = entry[1]
                actions.close(bufnr)
                vim.fn.chdir(dir)
                require('lz.n').trigger_load('neo-tree.nvim')
                require("neo-tree.command").execute({ source_name = "filesystem", action = "focus", dir = dir })
                require("telescope.builtin").find_files({ cwd = dir })
              end)
              return true
            end,
          }):find()
        end, { desc = "Recent projects" })
      '';
    };
  };
}
