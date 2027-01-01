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
local WindowsComp = Component:extend()

function WindowsComp:init(options)
  tabline_common.ensure_tab_commands()
  WindowsComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, windows_defaults)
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
    local disp = utils.stl_escape(tabline_common.buf_display_name(ctx, {
      filetype_names = opts.filetype_names,
      show_filename_only = true,
      hide_filename_extension = false,
    }))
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
  ctx.len = vim.fn.strchars(name)

  local hl = highlight.component_format_highlight(
    self._win_hls[ctx.current and 'active' or 'inactive'],
    ctx.current
  )
  local line = hl .. '%' .. ctx.winid .. '@LuaLinhaSwitchWin@' .. name .. '%T'
  local sec = opts.self.section
  if sec < 'x' and not ctx.first then
    local sep = (ctx.current or ctx.aftercurrent)
        and (opts.section_separators.left ~= '' and ('%Z{' .. opts.section_separators.left .. '}') or '')
      or (opts.component_separators.left or '')
    if sep ~= '' then
      line = sep .. line
      ctx.len = ctx.len + vim.fn.strchars(sep)
    end
  elseif sec >= 'x' and not ctx.last then
    local sep = (ctx.current or ctx.beforecurrent)
        and (opts.section_separators.right ~= '' and ('%z{' .. opts.section_separators.right .. '}') or '')
      or (opts.component_separators.right or '')
    if sep ~= '' then
      line = line .. sep
      ctx.len = ctx.len + vim.fn.strchars(sep)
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
      local bt = vim.bo[b].buftype
      if not vim.tbl_contains(opts.disabled_buftypes or {}, bt) then
        local idx = #wins + 1
        local ctx = {
          winid = winid,
          winnr = idx,
          bufnr = b,
          file = api.nvim_buf_get_name(b),
          filetype = vim.bo[b].filetype,
          buftype = bt,
          modified = opts.show_modified_status and vim.bo[b].modified or false,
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

  local rendered = { self:_render_win(wins[cur_idx]) }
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
      table.insert(rendered, 1, s)
    end
    if after then
      local s = self:_render_win(after)
      total_len = total_len + after.len
      if total_len > max_len then
        break
      end
      rendered[#rendered + 1] = s
    end
  end
  if total_len > max_len then
    if before then
      before.ellipse = true
      before.first = true
      table.insert(rendered, 1, self:_render_win(before))
    end
    if after then
      after.ellipse = true
      after.last = true
      rendered[#rendered + 1] = self:_render_win(after)
    end
  end
  return table.concat(rendered)
end

function WindowsComp:draw(default_hl, is_focused)
  self.status = ''
  self.applied_separator = ''
  self.default_hl = default_hl
  self.is_focused = is_focused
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
