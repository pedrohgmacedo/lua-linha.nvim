--- Built-in extensions (lazy, man, mason, oil, quickfix, fugitive, aerial, trouble).
local M = {}

local builtins = {}

builtins.lazy = function()
  local ok, lazy = pcall(require, 'lazy')
  if not ok then
    return nil
  end
  local ok_status, lazy_status = pcall(require, 'lazy.status')
  local c_section = {}
  if ok_status then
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
          if not ok then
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
          if ok then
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
