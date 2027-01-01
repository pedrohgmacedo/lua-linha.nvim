--- Default configuration & normalization (accepts `lualine_a..z`, `lua_linha_a..z`, or `a..z`).

---@class lua_linha.Separators
---@field left string
---@field right string

---@class lua_linha.DisabledFiletypesSet
---@field statusline table<string, boolean?>
---@field winbar table<string, boolean?>

---@class lua_linha.Options
---@field icons_enabled boolean
---@field theme string|table|function
---@field component_separators lua_linha.Separators
---@field section_separators lua_linha.Separators
---@field disabled_filetypes table
---@field disabled_filetypes_set? lua_linha.DisabledFiletypesSet
---@field ignore_focus string[]|fun(win: integer): boolean
---@field ignore_focus_set? table<string, boolean?>
---@field always_divide_middle boolean
---@field always_show_tabline boolean
---@field globalstatus boolean
---@field refresh { statusline: integer, tabline: integer, winbar: integer, refresh_time: integer }

---@class lua_linha.Config
---@field options lua_linha.Options
---@field sections table<string, table>
---@field inactive_sections table<string, table>
---@field tabline table<string, table>
---@field winbar table<string, table>
---@field inactive_winbar table<string, table>
---@field extensions (string|table)[]

local M = {}

local section_letters = { 'a', 'b', 'c', 'x', 'y', 'z' }

local defaults = {
  options = {
    icons_enabled = true,
    theme = 'auto',
    component_separators = { left = '', right = '' },
    section_separators = { left = '', right = '' },
    disabled_filetypes = {
      statusline = {},
      winbar = {},
    },
    ignore_focus = {},
    always_divide_middle = true,
    always_show_tabline = true,
    globalstatus = false,
    refresh = {
      statusline = 1000,
      tabline = 1000,
      winbar = 1000,
      refresh_time = 16,
    },
  },
  sections = {
    a = { 'mode' },
    b = { 'branch', 'diff', 'diagnostics' },
    c = { 'filename' },
    x = { 'encoding', 'fileformat', 'filetype' },
    y = { 'progress' },
    z = { 'location' },
  },
  inactive_sections = {
    a = {},
    b = {},
    c = { 'filename' },
    x = { 'location' },
    y = {},
    z = {},
  },
  tabline = {},
  winbar = {},
  inactive_winbar = {},
  extensions = {},
}

local function normalize_separators(sep, fallback)
  if sep == nil then
    return vim.deepcopy(fallback)
  end
  if type(sep) == 'string' then
    return { left = sep, right = sep }
  end
  return {
    left = sep.left or '',
    right = sep.right or '',
  }
end

local function normalize_disabled_filetypes(df)
  if type(df) ~= 'table' then
    return { statusline = {}, winbar = {} }
  end
  local stl = {}
  local wb = {}
  for _, ft in ipairs(df) do
    stl[ft] = true
    wb[ft] = true
  end
  if type(df.statusline) == 'table' then
    for _, ft in ipairs(df.statusline) do
      stl[ft] = true
    end
  end
  if type(df.winbar) == 'table' then
    for _, ft in ipairs(df.winbar) do
      wb[ft] = true
    end
  end
  return { statusline = stl, winbar = wb }
end

local function list_to_set(tbl)
  if type(tbl) ~= 'table' then
    return {}
  end
  local set = {}
  for _, v in ipairs(tbl) do
    set[v] = true
  end
  return set
end

--- Normalize section keys (`a..z`, `lua_linha_a..z`, or `lualine_a..z`) into canonical `a..z`.
---@param raw table?
---@param target table
function M.merge_sections(raw, target)
  if type(raw) ~= 'table' then
    return
  end
  for _, letter in ipairs(section_letters) do
    local val = raw[letter]
    if val == nil then
      val = raw['lua_linha_' .. letter]
    end
    if val == nil then
      val = raw['lualine_' .. letter]
    end
    if val ~= nil then
      target[letter] = val
    end
  end
end

---@param user_cfg? table
---@return lua_linha.Config
function M.apply(user_cfg)
  ---@type lua_linha.Config
  local base = vim.deepcopy(defaults)
  base.options.globalstatus = vim.go.laststatus == 3
  user_cfg = user_cfg or {}

  if type(user_cfg.options) == 'table' then
    base.options = vim.tbl_deep_extend('force', base.options, user_cfg.options)
  end

  base.options.component_separators =
    normalize_separators(base.options.component_separators, defaults.options.component_separators)
  base.options.section_separators =
    normalize_separators(base.options.section_separators, defaults.options.section_separators)
  base.options.disabled_filetypes_set = normalize_disabled_filetypes(base.options.disabled_filetypes)
  if type(base.options.ignore_focus) == 'table' then
    base.options.ignore_focus_set = list_to_set(base.options.ignore_focus)
  end

  for _, area in ipairs({ 'sections', 'inactive_sections', 'tabline', 'winbar', 'inactive_winbar' }) do
    if type(user_cfg[area]) == 'table' then
      M.merge_sections(user_cfg[area], base[area])
    end
  end

  if type(user_cfg.extensions) == 'table' then
    base.extensions = user_cfg.extensions
  end

  return base
end

return M
