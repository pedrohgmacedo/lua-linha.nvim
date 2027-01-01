--- Built-in extensions for active Neovim plugins.
local mode_util = require('lua-linha.utils.mode')
local M = {}

local builtins = {}

local function short_cwd()
  return vim.fn.fnamemodify(vim.fn.getcwd(), ':~')
end

builtins.lazy = function()
  local ok, lazy = pcall(require, 'lazy')
  if not ok or not lazy then
    return nil
  end
  local ok_status, lazy_status = pcall(require, 'lazy.status')
  local c_section = {}
  if ok_status and lazy_status then
    c_section = { { lazy_status.updates, cond = lazy_status.has_updates } }
  end
  return {
    filetypes = { 'lazy' },
    sections = {
      a = { function() return 'lazy 💤' end },
      b = {
        function()
          local st = lazy.stats()
          return 'loaded: ' .. st.loaded .. '/' .. st.count
        end,
      },
      c = c_section,
    },
  }
end

builtins.man = function()
  return {
    filetypes = { 'man' },
    sections = {
      a = { function() return 'MAN' end },
      b = { { 'filename', file_status = false } },
      y = { 'progress' },
      z = { 'location' },
    },
  }
end

builtins.mason = function()
  return {
    filetypes = { 'mason' },
    sections = {
      a = { function() return 'Mason' end },
      b = {
        function()
          local ok, reg = pcall(require, 'mason-registry')
          if not ok or not reg then
            return ''
          end
          return 'Installed: ' .. #reg.get_installed_packages() .. '/' .. #reg.get_all_package_specs()
        end,
      },
    },
  }
end

builtins.oil = function()
  return {
    filetypes = { 'oil' },
    sections = {
      a = {
        function()
          local ok, oil = pcall(require, 'oil')
          if ok and oil then
            return vim.fn.fnamemodify(oil.get_current_dir() or '', ':~')
          end
          return ''
        end,
      },
    },
  }
end

builtins.quickfix = function()
  local function is_loclist()
    return vim.fn.getloclist(0, { filewinid = 1 }).filewinid ~= 0
  end
  return {
    filetypes = { 'qf' },
    init = function()
      vim.g.qf_disable_statusline = true
    end,
    sections = {
      a = { function() return is_loclist() and 'Location List' or 'Quickfix List' end },
      b = {
        function()
          if is_loclist() then
            return vim.fn.getloclist(0, { title = 0 }).title or ''
          end
          return vim.fn.getqflist({ title = 0 }).title or ''
        end,
      },
      z = { 'location' },
    },
  }
end

builtins.fugitive = function()
  return {
    filetypes = { 'fugitive' },
    sections = {
      a = { function() return 'Fugitive' end },
      b = { 'branch' },
    },
  }
end

builtins.aerial = function()
  return {
    filetypes = { 'aerial' },
    sections = {
      a = { function() return 'Aerial' end },
      z = { 'location' },
    },
  }
end

builtins.trouble = function()
  return {
    filetypes = { 'trouble', 'Trouble' },
    sections = {
      a = { function() return 'Trouble' end },
      z = { 'location' },
    },
  }
end

builtins['neo-tree'] = function()
  return { filetypes = { 'neo-tree' }, sections = { a = { short_cwd } } }
end

builtins['nvim-tree'] = function()
  return { filetypes = { 'NvimTree' }, sections = { a = { short_cwd } } }
end

builtins.toggleterm = function()
  return {
    filetypes = { 'toggleterm' },
    sections = {
      a = {
        function()
          return 'ToggleTerm #' .. tostring(vim.b.toggle_number or '')
        end,
      },
    },
  }
end

builtins['nvim-dap-ui'] = function()
  return {
    filetypes = {
      'dap-repl',
      'dapui_console',
      'dapui_watches',
      'dapui_stacks',
      'dapui_breakpoints',
      'dapui_scopes',
    },
    sections = { a = { { 'filename', file_status = false } } },
  }
end

builtins.fzf = function()
  local function fzf_picker()
    local ok, fzf = pcall(require, 'fzf-lua')
    if not ok or not fzf then
      return ''
    end
    local info = fzf.get_info()
    return info and info.fnc and tostring(info.fnc):gsub('"', '') or ''
  end
  local function fzf_element()
    local ok, fzf = pcall(require, 'fzf-lua')
    if not ok or not fzf then
      return ''
    end
    local info = fzf.get_info()
    if info and info.selected and fzf.path and fzf.path.entry_to_file then
      local entry = fzf.path.entry_to_file(info.selected)
      return entry and entry.path or ''
    end
    return ''
  end
  return {
    filetypes = { 'fzf' },
    sections = {
      a = { function() return 'FZF' end },
      y = { fzf_element },
      z = { fzf_picker },
    },
  }
end

builtins.overseer = function()
  return {
    filetypes = { 'OverseerList' },
    sections = { a = { function() return 'OverseerList' end } },
  }
end

builtins.avante = function()
  return {
    filetypes = { 'Avante', 'AvanteInput', 'AvanteSelectedCode', 'AvanteSelectedFiles', 'AvanteTodos' },
    sections = {
      a = {
        function()
          local ft = vim.bo.filetype
          if ft == 'Avante' then
            return 'Output'
          elseif ft == 'AvanteInput' then
            return mode_util.get_mode()
          elseif ft == 'AvanteSelectedCode' then
            local max_shown = vim.api.nvim_win_get_height(0)
            local ok, acfg = pcall(require, 'avante.config')
            if ok and acfg and acfg.windows and acfg.windows.sidebar_header and acfg.windows.sidebar_header.enabled then
              max_shown = max_shown - 1
            end
            local n = vim.api.nvim_buf_line_count(0)
            return string.format('Code Fragment: %s%d lines', max_shown < n and (max_shown .. '/') or '', n)
          elseif ft == 'AvanteSelectedFiles' then
            return 'Total Files: ' .. vim.api.nvim_buf_line_count(0)
          elseif ft == 'AvanteTodos' then
            local todos = vim.api.nvim_buf_get_lines(0, 0, -1, false)
            local done = 0
            for _, line in ipairs(todos) do
              if line:sub(1, 3) == '[x]' then
                done = done + 1
              end
            end
            return string.format('Todos: %d/%d', done, #todos)
          end
          return ''
        end,
      },
    },
  }
end

builtins.assistant = function()
  local ok, assistant = pcall(require, 'assistant')
  if not ok or not assistant then
    return nil
  end
  return {
    filetypes = {
      'assistant-panel',
      'assistant-previewer',
      'assistant-picker',
      'assistant-dialog',
      'assistant-patcher',
    },
    sections = {
      a = { function() return 'Assistant' end },
      b = { function() return vim.bo.filetype:match('%w+.(%w+)') or '' end },
      c = {
        function()
          local key = vim.bo.filetype:match('%w+.(%w+)')
          return key and assistant.status()[key] or ''
        end,
      },
    },
  }
end

---@param list (string|table)[]
---@return table<string, table>
function M.load(list)
  local by_ft = {}
  for _, ext in ipairs(list or {}) do
    local spec = nil
    if type(ext) == 'string' then
      local factory = builtins[ext]
      if factory then
        spec = factory()
      else
        for _, prefix in ipairs({ 'lua-linha.extensions.', 'lualine.extensions.' }) do
          local ok, loaded = pcall(require, prefix .. ext)
          if ok and type(loaded) == 'table' then
            spec = loaded
            break
          end
        end
      end
    elseif type(ext) == 'table' then
      spec = ext
    end

    if type(spec) == 'table' and type(spec.filetypes) == 'table' then
      if type(spec.init) == 'function' then
        pcall(spec.init)
      end
      for _, ft in ipairs(spec.filetypes) do
        by_ft[ft] = spec
      end
    end
  end
  return by_ft
end

return M
