--- Theme loading and highlight group management (compatible with `lualine.themes.*` & `lualine_*` hl names).
local api = vim.api
local mode_util = require('lua-linha.utils.mode')
local utils = require('lua-linha.utils.utils')

local M = {}
M.generation = 0 ---@type integer

local section_fallback = { x = 'c', y = 'b', z = 'a' }
local section_letters = { 'a', 'b', 'c', 'x', 'y', 'z' }
local all_modes = { 'normal', 'insert', 'visual', 'replace', 'command', 'terminal', 'inactive' }
local gui_flags = { 'bold', 'italic', 'underline', 'undercurl', 'strikethrough', 'reverse' }

---@type table<string, table>?
local active_theme = nil
---@type table<string, table?>
local defined_hls = {}
---@type table<string, table<string, string?>?>
local transitional_cache = {}
---@type table<string, table<string, string?>?>
local transitional_fmt_cache = {}
---@type table<string, table<string, string?>?>
local section_hl_name = {}
---@type table<string, table<string, string?>?>
local section_hl_formatted = {}
local custom_hl_seq = 0

local function hex_to_rgb(hex)
  if type(hex) ~= 'string' then
    return nil
  end
  local h = hex:gsub('^#', '')
  if #h ~= 6 then
    return nil
  end
  local r = tonumber(h:sub(1, 2), 16)
  local g = tonumber(h:sub(3, 4), 16)
  local b = tonumber(h:sub(5, 6), 16)
  if not r or not g or not b then
    return nil
  end
  return r, g, b
end

local function clamp(v, lo, hi)
  return math.max(lo, math.min(hi, v))
end

local function adjust_brightness(hex, delta)
  local r, g, b = hex_to_rgb(hex)
  if not r then
    return hex
  end
  return string.format(
    '#%02x%02x%02x',
    clamp(math.floor(r + delta), 0, 255),
    clamp(math.floor(g + delta), 0, 255),
    clamp(math.floor(b + delta), 0, 255)
  )
end

local function is_none(v)
  if v == nil then
    return true
  end
  if type(v) == 'string' then
    local low = v:lower()
    return low == '' or low == 'none'
  end
  return false
end

---@param name string
---@param spec table
function M.set_hl(name, spec)
  local prev = defined_hls[name]
  if prev and vim.deep_equal(prev, spec) then
    return
  end
  api.nvim_set_hl(0, name, spec)
  defined_hls[name] = spec
end

local function to_hl_spec(color, fallback_hl)
  if type(color) == 'string' then
    return { link = color }
  end
  if type(color) ~= 'table' then
    color = {}
  end

  ---@type table<string, any>
  local spec = { nocombine = true }
  local fg = color.fg
  local bg = color.bg

  if is_none(fg) and fallback_hl and not is_none(fallback_hl.fg) then
    fg = fallback_hl.fg
  end
  if is_none(bg) and fallback_hl and not is_none(fallback_hl.bg) then
    bg = fallback_hl.bg
  end

  if type(fg) == 'string' and not is_none(fg) then
    spec.fg = fg
  elseif type(fg) == 'number' then
    if fg <= 255 and not vim.go.termguicolors then
      spec.ctermfg = fg
    else
      spec.fg = fg
    end
  end

  if type(bg) == 'string' and not is_none(bg) then
    spec.bg = bg
  elseif type(bg) == 'number' then
    if bg <= 255 and not vim.go.termguicolors then
      spec.ctermbg = bg
    else
      spec.bg = bg
    end
  end

  if type(color.gui) == 'string' and color.gui ~= '' then
    for flag in color.gui:gmatch('[^,]+') do
      local f = vim.trim(flag):lower()
      if f ~= '' and f ~= 'none' then
        spec[f] = true
      end
    end
  end
  for i = 1, #gui_flags do
    local flag = gui_flags[i]
    if color[flag] ~= nil then
      spec[flag] = color[flag]
    end
  end

  return spec
end

local function resolve_theme_color(theme, mode, section)
  local m = theme[mode]
  if m and m[section] then
    return m[section]
  end
  local fb_sec = section_fallback[section]
  if fb_sec and m and m[fb_sec] then
    return m[fb_sec]
  end
  local norm = theme.normal
  if norm then
    if norm[section] then
      return norm[section]
    end
    if fb_sec and norm[fb_sec] then
      return norm[fb_sec]
    end
  end
  return nil
end

local function build_auto_theme()
  local normal = utils.extract_highlight_colors('Normal') or {}
  local stl = utils.extract_highlight_colors('StatusLine') or {}
  local stl_nc = utils.extract_highlight_colors('StatusLineNC') or {}

  local is_light = vim.go.background == 'light'
  local base_bg = normal.bg or (is_light and '#fafafa' or '#282c34')
  local base_fg = normal.fg or (is_light and '#383a42' or '#abb2bf')

  local c_bg = stl.bg or adjust_brightness(base_bg, is_light and -14 or 12)
  local c_fg = stl.fg or base_fg
  local b_bg = adjust_brightness(c_bg, is_light and -16 or 18)
  local b_fg = base_fg

  local function pick_accent(groups, fallback)
    for _, grp in ipairs(groups) do
      local c = utils.extract_highlight_colors(grp)
      if c and c.fg and c.fg ~= base_fg and c.fg ~= base_bg then
        return c.fg
      end
      if c and c.bg and c.bg ~= base_bg then
        return c.bg
      end
    end
    return fallback
  end

  local accent_normal = pick_accent({ 'Function', 'Directory', 'Identifier' }, is_light and '#4078f2' or '#61afef')
  local accent_insert = pick_accent({ 'String', 'DiffAdd', 'DiagnosticOk' }, is_light and '#50a14f' or '#98c379')
  local accent_visual = pick_accent({ 'Statement', 'Keyword', 'Type' }, is_light and '#a626a4' or '#c678dd')
  local accent_replace = pick_accent({ 'ErrorMsg', 'DiffDelete', 'DiagnosticError' }, is_light and '#e45649' or '#e06c75')
  local accent_command = pick_accent({ 'Constant', 'DiagnosticWarn', 'WarningMsg' }, is_light and '#c18401' or '#e5c07b')
  local accent_term = pick_accent({ 'Special', 'DiagnosticInfo' }, is_light and '#0184bc' or '#56b6c2')

  local a_fg = base_bg
  local nc_fg = stl_nc.fg or adjust_brightness(base_fg, is_light and 40 or -40)
  local nc_bg = stl_nc.bg or c_bg

  return {
    normal = {
      a = { fg = a_fg, bg = accent_normal, gui = 'bold' },
      b = { fg = b_fg, bg = b_bg },
      c = { fg = c_fg, bg = c_bg },
    },
    insert = {
      a = { fg = a_fg, bg = accent_insert, gui = 'bold' },
      b = { fg = b_fg, bg = b_bg },
      c = { fg = c_fg, bg = c_bg },
    },
    visual = {
      a = { fg = a_fg, bg = accent_visual, gui = 'bold' },
      b = { fg = b_fg, bg = b_bg },
      c = { fg = c_fg, bg = c_bg },
    },
    replace = {
      a = { fg = a_fg, bg = accent_replace, gui = 'bold' },
      b = { fg = b_fg, bg = b_bg },
      c = { fg = c_fg, bg = c_bg },
    },
    command = {
      a = { fg = a_fg, bg = accent_command, gui = 'bold' },
      b = { fg = b_fg, bg = b_bg },
      c = { fg = c_fg, bg = c_bg },
    },
    terminal = {
      a = { fg = a_fg, bg = accent_term, gui = 'bold' },
      b = { fg = b_fg, bg = b_bg },
      c = { fg = c_fg, bg = c_bg },
    },
    inactive = {
      a = { fg = nc_fg, bg = nc_bg, gui = 'bold' },
      b = { fg = nc_fg, bg = nc_bg },
      c = { fg = nc_fg, bg = nc_bg },
    },
  }
end

local function try_require_theme(name, reload)
  if type(name) ~= 'string' or name == '' or name == 'auto' then
    return nil
  end
  for _, prefix in ipairs({ 'lualine.themes.', 'lua-linha.themes.' }) do
    local mod = prefix .. name
    if reload then
      package.loaded[mod] = nil
    end
    local ok, theme = pcall(require, mod)
    if ok and type(theme) == 'table' then
      return theme
    end
  end
  return nil
end

--- Load a theme by name, table, function, or 'auto'.
--- Searches `lualine.themes.<name>` first (external colorscheme themes), then `lua-linha.themes.<name>`.
---@param theme_opt string|table|function|nil
---@param reload? boolean
---@return table<string, table<string, any>>
function M.load_theme(theme_opt, reload)
  if type(theme_opt) == 'function' then
    local ok, dynamic = pcall(theme_opt)
    if ok then
      theme_opt = dynamic
    else
      theme_opt = 'auto'
    end
  end

  if type(theme_opt) == 'table' then
    return theme_opt
  end

  if type(theme_opt) == 'string' and theme_opt ~= '' and theme_opt ~= 'auto' then
    local found = try_require_theme(theme_opt, reload)
    if found then
      return found
    end
  end

  -- Fall back to 'auto': try active colorscheme's theme before synthesizing one.
  local cs = vim.g.colors_name
  if type(cs) == 'string' and cs ~= '' then
    local cs_name = vim.startswith(cs, 'base16') and 'base16' or cs
    local found = try_require_theme(cs_name, reload)
    if found then
      return found
    end
  end

  return build_auto_theme()
end

--- Create `lualine_<section>_<mode>` highlight groups for the active theme.
---@param theme table
function M.create_highlight_groups(theme)
  M.generation = M.generation + 1
  defined_hls = {}
  transitional_cache = {}
  transitional_fmt_cache = {}
  section_hl_name = {}
  section_hl_formatted = {}
  custom_hl_seq = 0
  active_theme = theme

  local normal_hl = utils.extract_highlight_colors('Normal') or {}
  M.set_hl('lualine_transparent', {
    fg = normal_hl.fg,
    bg = normal_hl.bg,
    nocombine = true,
  })

  for _, mode in ipairs(all_modes) do
    local mode_tbl = theme[mode]
    if type(mode_tbl) == 'table' then
      for section, color in pairs(mode_tbl) do
        M.set_hl('lualine_' .. section .. '_' .. mode, to_hl_spec(color))
      end
    end
  end

  -- Precompute all 7 modes x 6 canonical sections once per theme generation so
  -- hot-path `format_highlight` / `get_section_hl_name` do a single O(1) lookup (0 gsub/concat).
  for _, mode in ipairs(all_modes) do
    local suffix = '_' .. mode
    local names = {}
    local fmts = {}
    for _, sec in ipairs(section_letters) do
      local resolved = 'lualine_c_normal'
      local fb = section_fallback[sec]
      local cand = 'lualine_' .. sec .. suffix
      if defined_hls[cand] then
        resolved = cand
      elseif fb and defined_hls['lualine_' .. fb .. suffix] then
        resolved = 'lualine_' .. fb .. suffix
      elseif defined_hls['lualine_' .. sec .. '_normal'] then
        resolved = 'lualine_' .. sec .. '_normal'
      elseif fb and defined_hls['lualine_' .. fb .. '_normal'] then
        resolved = 'lualine_' .. fb .. '_normal'
      end
      names[sec] = resolved
      fmts[sec] = '%#' .. resolved .. '#'
    end
    section_hl_name[suffix] = names
    section_hl_formatted[suffix] = fmts
  end
end

---@return string
function M.get_mode_suffix()
  return mode_util.get_mode_suffix()
end

---@param name string
---@return boolean
function M.highlight_exists(name)
  if defined_hls[name] ~= nil then
    return true
  end
  local ok, hl = pcall(api.nvim_get_hl, 0, { name = name, link = false })
  return ok and type(hl) == 'table' and next(hl) ~= nil
end

---@param section string e.g. 'a', 'lua_linha_a', or 'lualine_a'
---@param is_focused? boolean
---@param mode_suffix? string
---@return string
function M.get_section_hl_name(section, is_focused, mode_suffix)
  local sec = #section == 1 and section or section:gsub('^lua_linha_', ''):gsub('^lualine_', '')
  local suffix = (is_focused == false) and '_inactive' or (mode_suffix or mode_util.get_mode_suffix())
  local by_suffix = section_hl_name[suffix]
  if by_suffix then
    local cached = by_suffix[sec]
    if cached then
      return cached
    end
  end
  local name = 'lualine_' .. sec .. suffix
  if defined_hls[name] then
    return name
  end
  local fb = section_fallback[sec]
  if fb then
    local fb_name = 'lualine_' .. fb .. suffix
    if defined_hls[fb_name] then
      return fb_name
    end
  end
  local norm_name = 'lualine_' .. sec .. '_normal'
  if defined_hls[norm_name] then
    return norm_name
  end
  if fb then
    local norm_fb = 'lualine_' .. fb .. '_normal'
    if defined_hls[norm_fb] then
      return norm_fb
    end
  end
  return 'lualine_c_normal'
end

---@param section string
---@param is_focused? boolean
---@param mode_suffix? string
---@return string
function M.format_highlight(section, is_focused, mode_suffix)
  if #section == 1 then
    local suffix = (is_focused == false) and '_inactive' or (mode_suffix or mode_util.get_mode_suffix())
    local by_suffix = section_hl_formatted[suffix]
    if by_suffix then
      local cached = by_suffix[section]
      if cached then
        return cached
      end
    end
  end
  return '%#' .. M.get_section_hl_name(section, is_focused, mode_suffix) .. '#'
end

---@param color string|table|function
---@param tag string
---@param options table
---@return table?
function M.create_component_highlight_group(color, tag, options)
  if color == nil then
    return nil
  end
  local sec = (options and options.self and options.self.section) or 'c'
  local clean_tag = tostring(tag or 'custom'):gsub('[^%w_]', '_')

  if type(color) == 'string' then
    return { name = color, formatted = '%#' .. color .. '#', is_link = true, no_mode = true }
  end

  if type(color) == 'function' then
    custom_hl_seq = custom_hl_seq + 1
    return {
      name = 'lualine_' .. sec .. '_' .. clean_tag .. '_' .. custom_hl_seq,
      fn = color,
      section = sec,
    }
  end

  if type(color) == 'table' then
    local base_name = 'lualine_' .. sec .. '_' .. clean_tag
    if defined_hls[base_name .. '_normal'] then
      custom_hl_seq = custom_hl_seq + 1
      base_name = base_name .. '_' .. custom_hl_seq
    end
    -- Precompute formatted `%#<name>#` per mode to avoid per-draw string concatenation.
    local formatted = {}
    for _, mode in ipairs(all_modes) do
      local fallback_raw = active_theme and resolve_theme_color(active_theme, mode, sec) or nil
      local fallback_hl
      if type(fallback_raw) == 'string' then
        fallback_hl = utils.extract_highlight_colors(fallback_raw)
      elseif type(fallback_raw) == 'table' then
        fallback_hl = fallback_raw
      end
      local full = base_name .. '_' .. mode
      M.set_hl(full, to_hl_spec(color, fallback_hl))
      formatted['_' .. mode] = '%#' .. full .. '#'
    end
    return { name = base_name, formatted = formatted, no_mode = false, section = sec }
  end

  return nil
end

---@param hl_handle table|string|nil
---@param is_focused? boolean
---@param mode_suffix? string
---@return string
function M.component_format_highlight(hl_handle, is_focused, mode_suffix)
  if not hl_handle then
    return ''
  end
  if type(hl_handle) == 'string' then
    return '%#' .. hl_handle .. '#'
  end
  if hl_handle.fn then
    hl_handle.last_has_bg = false
    local res = hl_handle.fn({ section = hl_handle.section })
    if type(res) == 'string' and res ~= '' then
      hl_handle.last_has_bg = true
      return '%#' .. res .. '#'
    elseif type(res) == 'table' then
      hl_handle.last_has_bg = res.bg ~= nil and res.bg ~= '' and res.bg ~= 'NONE' and res.bg ~= 'none'
      local suffix = (is_focused == false) and '_inactive' or (mode_suffix or mode_util.get_mode_suffix())
      local mode = suffix:sub(2)
      local fallback_raw = active_theme and resolve_theme_color(active_theme, mode, hl_handle.section) or nil
      local fallback_hl = type(fallback_raw) == 'table' and fallback_raw or nil
      local hl_name = hl_handle.name .. suffix
      M.set_hl(hl_name, to_hl_spec(res, fallback_hl))
      return '%#' .. hl_name .. '#'
    end
    return ''
  end
  if hl_handle.no_mode then
    return hl_handle.formatted or ('%#' .. hl_handle.name .. '#')
  end
  local suffix = (is_focused == false) and '_inactive' or (mode_suffix or mode_util.get_mode_suffix())
  local formatted = hl_handle.formatted
  if formatted then
    return formatted[suffix] or formatted._normal or ('%#' .. hl_handle.name .. '_normal#')
  end
  local full = hl_handle.name .. suffix
  if defined_hls[full] then
    return '%#' .. full .. '#'
  end
  return '%#' .. hl_handle.name .. '_normal#'
end

-- 2-level `[left_hl][right_hl]` cache avoids allocating a composite key string per boundary.
---@param left_hl string
---@param right_hl string
---@return string
function M.get_transitional_hl(left_hl, right_hl)
  local row = transitional_cache[left_hl]
  if row then
    local cached = row[right_hl]
    if cached then
      return cached
    end
  end
  local l_bg = utils.extract_highlight_colors(left_hl, 'bg')
  local r_bg = utils.extract_highlight_colors(right_hl, 'bg')
  local name = 'lualine_transitional_' .. left_hl .. '_to_' .. right_hl
  ---@type table<string, any>
  local spec = { nocombine = true }
  if l_bg then
    spec.fg = l_bg
  end
  if r_bg then
    spec.bg = r_bg
  end
  M.set_hl(name, spec)
  if not row then
    row = {}
    transitional_cache[left_hl] = row
  end
  row[right_hl] = name
  local fmt_row = transitional_fmt_cache[left_hl]
  if not fmt_row then
    fmt_row = {}
    transitional_fmt_cache[left_hl] = fmt_row
  end
  fmt_row[right_hl] = '%#' .. name .. '#'
  return name
end

---@param left_hl string
---@param right_hl string
---@return string
function M.get_transitional_hl_formatted(left_hl, right_hl)
  local fmt_row = transitional_fmt_cache[left_hl]
  if fmt_row then
    local cached = fmt_row[right_hl]
    if cached then
      return cached
    end
  end
  return '%#' .. M.get_transitional_hl(left_hl, right_hl) .. '#'
end

---@param name string
---@return table?
function M.get_lualine_hl(name)
  return defined_hls[name]
end

return M
