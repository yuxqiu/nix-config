{
  flake.modules.homeManager.nvim = {
    programs.nixvim.extraConfigLua = ''
      _G._debounce_timers = {}

      -- Runs `fn` in the buffer current now, `ms` after the last call with `key`,
      -- unless the buffer was closed by then.
      _G.debounce = function(key, ms, fn)
        local buf = vim.api.nvim_get_current_buf()
        if _G._debounce_timers[key] then
          _G._debounce_timers[key]:stop()
          _G._debounce_timers[key]:close()
        end
        _G._debounce_timers[key] = vim.uv.new_timer()
        _G._debounce_timers[key]:start(ms, 0, function()
          _G._debounce_timers[key]:close()
          _G._debounce_timers[key] = nil
          vim.schedule(function()
            if vim.api.nvim_buf_is_loaded(buf) then
              vim.api.nvim_buf_call(buf, fn)
            end
          end)
        end)
      end

      -- `text` is one multiline string; nvim_buf_set_lines splits it on "\n".
      _G.open_result_split = function(title, text)
        local name = title or "Code Lens Result"
        -- Buffer names are unique: a new result replaces an open one.
        if vim.fn.bufexists(name) == 1 then
          vim.api.nvim_buf_delete(vim.fn.bufadd(name), { force = true })
        end
        local buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
        vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
        vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
        vim.api.nvim_set_option_value("filetype", "log", { buf = buf })
        vim.cmd("belowright split")
        vim.api.nvim_win_set_buf(0, buf)
        vim.api.nvim_buf_set_name(buf, name)
      end
    '';
  };
}
