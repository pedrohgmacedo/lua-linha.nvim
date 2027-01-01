--- Tabline `windows` component.
local api = vim.api
local Component = require('lua-linha.component')
local highlight = require('lua-linha.highlight')
local utils = require('lua-linha.utils.utils')
local tabline_common = require('lua-linha.components._tabline_common')

local windows_defaults = {
  show_modified_status = true,
  mode = 0,
  max_length = 0,
  filetype_names = {
    TelescopePrompt = 'Telescope',
    dashboard = 'Dashboard',
    packer = 'Packer',
    fzf = 'FZF',
    alpha = 'Alpha',
  },
  disabled_buftypes = { 'quickfix', 'prompt' },
  use_mode_colors = false,
  windows_color = { active = nil, inactive = nil },
  symbols = { modified = ' ●' },
}

---@class lua_linha.WindowsComp : lua_linha.Component
---@field _disabled_buftypes_set table<string, boolean?>
---@field _display_opts table
local WindowsComp = Component:extend()

function WindowsComp:init(options)
  tabline_common.ensure_tab_commands()
  WindowsComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, windows_defaults)
  local disabled = {}
  for _, bt in ipairs(self.options.disabled_buftypes or {}) do
    disabled[bt] = true
  end
  self._disabled_buftypes_set = disabled
  self._display_opts = {
    filetype_names = self.options.filetype_names,
    show_filename_only = true,
    hide_filename_extension = false,
  }
  self:_build_win_hls()
end

function WindowsComp:_build_win_hls()
  local sec = self.options.self.section
  local wc = self.options.windows_color or {}
  local active_spec = wc.active
  if active_spec == nil then
    if self.options.use_mode_colors then
      active_spec = function()
        return highlight.get_section_hl_name(sec, true)
      end
    else
      active_spec = highlight.get_section_hl_name(sec, true)
    end
  end
  local inactive_spec = wc.inactive or highlight.get_section_hl_name(sec, false)
  self._win_hls = {
    active = self:create_hl(active_spec, 'windows_active'),
    inactive = self:create_hl(inactive_spec, 'windows_inactive'),
  }
  self._win_hl_gen = highlight.generation
end

function WindowsComp:_render_win(ctx)
  local opts = self.options
  local name
  if ctx.ellipse then
    name = '...'
  else
    local disp = utils.stl_escape(tabline_common.buf_display_name(ctx, self._display_opts))
    if opts.fmt then
      disp = opts.fmt(disp, ctx) or ''
    end
    local mod = ctx.modified and (opts.symbols.modified or '') or ''
    if opts.mode == 1 then
      name = tostring(ctx.winnr) .. mod
    elseif opts.mode == 2 then
      name = tostring(ctx.winnr) .. ' ' .. disp .. mod
    else
      name = disp .. mod
    end
  end
  name = utils.apply_padding(name, opts.padding)
  ctx.len = api.nvim_strwidth(name)

  local hl = highlight.component_format_highlight(
    self._win_hls[ctx.current and 'active' or 'inactive'],
    ctx.current,
    self._mode_suffix
  )
  local line = hl .. '%' .. ctx.winid .. '@LuaLinhaSwitchWin@' .. name .. '%T'
  local sec = opts.self.section
  if sec < 'x' and not ctx.first then
    local use_sec = ctx.current or ctx.aftercurrent
    local raw_sep = use_sec and (opts.section_separators.left or '') or (opts.component_separators.left or '')
    if raw_sep ~= '' then
      local sep = use_sec and ('%Z{' .. raw_sep .. '}') or raw_sep
      line = sep .. line
      ctx.len = ctx.len + api.nvim_strwidth(raw_sep)
    end
  elseif sec >= 'x' and not ctx.last then
    local use_sec = ctx.current or ctx.beforecurrent
    local raw_sep = use_sec and (opts.section_separators.right or '') or (opts.component_separators.right or '')
    if raw_sep ~= '' then
      local sep = use_sec and ('%z{' .. raw_sep .. '}') or raw_sep
      line = line .. sep
      ctx.len = ctx.len + api.nvim_strwidth(raw_sep)
    end
  end
  return line
end

function WindowsComp:update_status()
  if self._win_hl_gen ~= highlight.generation then
    self:_build_win_hls()
  end
  local opts = self.options
  local cur_win = api.nvim_get_current_win()
  local wins = {}
  local cur_idx = 1
  for _, winid in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_is_valid(winid) and not utils.is_floating_win(winid) then
      local b = api.nvim_win_get_buf(winid)
      local bo = vim.bo[b]
      local bt = bo.buftype
      if not self._disabled_buftypes_set[bt] then
        local idx = #wins + 1
        local ctx = {
          winid = winid,
          winnr = idx,
          bufnr = b,
          file = api.nvim_buf_get_name(b),
          filetype = bo.filetype,
          buftype = bt,
          modified = opts.show_modified_status and bo.modified or false,
          current = (winid == cur_win),
        }
        if ctx.current then
          cur_idx = idx
        end
        wins[idx] = ctx
      end
    end
  end
  if #wins == 0 then
    return ''
  end
  wins[1].first = true
  wins[#wins].last = true
  if wins[cur_idx - 1] then
    wins[cur_idx - 1].beforecurrent = true
  end
  if wins[cur_idx + 1] then
    wins[cur_idx + 1].aftercurrent = true
  end

  local max_len = opts.max_length
  if type(max_len) == 'function' then
    max_len = max_len(self)
  end
  if not max_len or max_len == 0 then
    max_len = math.floor(vim.go.columns * 2 / 3)
  end

  local center = self:_render_win(wins[cur_idx])
  local left_rev = {}
  local right = {}
  local total_len = wins[cur_idx].len
  local i = 0
  local before, after
  while true do
    i = i + 1
    before = wins[cur_idx - i]
    after = wins[cur_idx + i]
    if not before and not after then
      break
    end
    if before then
      local s = self:_render_win(before)
      total_len = total_len + before.len
      if total_len > max_len then
        break
      end
      left_rev[#left_rev + 1] = s
    end
    if after then
      local s = self:_render_win(after)
      total_len = total_len + after.len
      if total_len > max_len then
        break
      end
      right[#right + 1] = s
    end
  end
  if total_len > max_len then
    if before then
      before.ellipse = true
      before.first = true
      left_rev[#left_rev + 1] = self:_render_win(before)
    end
    if after then
      after.ellipse = true
      after.last = true
      right[#right + 1] = self:_render_win(after)
    end
  end
  return tabline_common.join_around(left_rev, center, right)
end

function WindowsComp:draw(default_hl, is_focused, mode_suffix)
  self.status = ''
  self.applied_separator = ''
  self.default_hl = default_hl
  self.is_focused = is_focused
  self._mode_suffix = mode_suffix
  if self.options.cond ~= nil and self.options.cond() ~= true then
    return ''
  end
  local s = self:update_status()
  if #s > 0 then
    self.status = s
    self:apply_section_separators()
    self:apply_separator()
  end
  return self.status
end

return WindowsComp
