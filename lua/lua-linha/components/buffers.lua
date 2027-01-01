--- Tabline `buffers` component.
local api = vim.api
local Component = require('lua-linha.component')
local highlight = require('lua-linha.highlight')
local utils = require('lua-linha.utils.utils')
local tabline_common = require('lua-linha.components._tabline_common')

local buffers_defaults = {
  show_filename_only = true,
  hide_filename_extension = false,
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
  use_mode_colors = false,
  buffers_color = { active = nil, inactive = nil },
  symbols = { modified = ' ●', alternate_file = '#', directory = '' },
}

local function buf_icon(ctx, opts)
  if not opts.icons_enabled then
    return ''
  end
  if ctx.file ~= '' and vim.fn.isdirectory(ctx.file) == 1 then
    return (opts.symbols.directory or '') .. ' '
  end
  local ok, devicons = pcall(require, 'nvim-web-devicons')
  if not ok or not devicons then
    return ''
  end
  local icon = devicons.get_icon(vim.fn.fnamemodify(ctx.file, ':t'))
  if not icon then
    icon = devicons.get_icon_by_filetype(ctx.filetype)
  end
  return icon and (icon .. ' ') or '󰈙 '
end

---@class lua_linha.BuffersComp : lua_linha.Component
local BuffersComp = Component:extend()

function BuffersComp:init(options)
  tabline_common.ensure_tab_commands()
  BuffersComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, buffers_defaults)
  self:_build_buf_hls()
end

function BuffersComp:_build_buf_hls()
  local sec = self.options.self.section
  local bc = self.options.buffers_color or {}
  local active_spec = bc.active
  if active_spec == nil then
    if self.options.use_mode_colors then
      active_spec = function()
        return highlight.get_section_hl_name(sec, true)
      end
    else
      active_spec = highlight.get_section_hl_name(sec, true)
    end
  end
  local inactive_spec = bc.inactive or highlight.get_section_hl_name(sec, false)
  self._buf_hls = {
    active = self:create_hl(active_spec, 'buffers_active'),
    inactive = self:create_hl(inactive_spec, 'buffers_inactive'),
  }
  self._buf_hl_gen = highlight.generation
end

function BuffersComp:_render_buf(ctx)
  local opts = self.options
  local name
  if ctx.ellipse then
    name = '...'
  else
    local alt = ctx.alternate and (opts.symbols.alternate_file or '#') or ''
    local mod = ctx.modified and (opts.symbols.modified or '') or ''
    local disp = utils.stl_escape(tabline_common.buf_display_name(ctx, opts))
    if opts.fmt then
      disp = opts.fmt(disp, ctx) or ''
    end
    local icon = buf_icon(ctx, opts)
    if opts.mode == 1 then
      name = alt .. tostring(ctx.buf_index) .. ' ' .. mod
    elseif opts.mode == 2 then
      name = alt .. tostring(ctx.buf_index) .. ' ' .. icon .. disp .. mod
    elseif opts.mode == 3 then
      name = alt .. tostring(ctx.bufnr) .. ' ' .. mod
    elseif opts.mode == 4 then
      name = alt .. tostring(ctx.bufnr) .. ' ' .. icon .. disp .. mod
    else
      name = alt .. icon .. disp .. mod
    end
  end
  name = utils.apply_padding(name, opts.padding)
  ctx.len = vim.fn.strchars(name)

  local hl = highlight.component_format_highlight(
    self._buf_hls[ctx.current and 'active' or 'inactive'],
    ctx.current
  )
  local line = hl .. '%' .. ctx.bufnr .. '@LuaLinhaSwitchBuf@' .. name .. '%T'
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

function BuffersComp:update_status()
  if self._buf_hl_gen ~= highlight.generation then
    self:_build_buf_hls()
  end
  local opts = self.options
  local cur = api.nvim_get_current_buf()
  local alt = vim.fn.bufnr('#')
  local bufs = {}
  local cur_idx = 1
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) and vim.bo[b].buflisted then
      local idx = #bufs + 1
      local ctx = {
        bufnr = b,
        buf_index = idx,
        file = api.nvim_buf_get_name(b),
        filetype = vim.bo[b].filetype,
        buftype = vim.bo[b].buftype,
        modified = opts.show_modified_status and vim.bo[b].modified or false,
        current = (b == cur),
        alternate = (b == alt and b ~= cur),
      }
      if ctx.current then
        cur_idx = idx
      end
      bufs[idx] = ctx
    end
  end
  if #bufs == 0 then
    return ''
  end
  bufs[1].first = true
  bufs[#bufs].last = true
  if bufs[cur_idx - 1] then
    bufs[cur_idx - 1].beforecurrent = true
  end
  if bufs[cur_idx + 1] then
    bufs[cur_idx + 1].aftercurrent = true
  end

  local max_len = opts.max_length
  if type(max_len) == 'function' then
    max_len = max_len(self)
  end
  if not max_len or max_len == 0 then
    max_len = math.floor(vim.go.columns * 2 / 3)
  end

  local rendered = { self:_render_buf(bufs[cur_idx]) }
  local total_len = bufs[cur_idx].len
  local i = 0
  local before, after
  while true do
    i = i + 1
    before = bufs[cur_idx - i]
    after = bufs[cur_idx + i]
    if not before and not after then
      break
    end
    if before then
      local s = self:_render_buf(before)
      total_len = total_len + before.len
      if total_len > max_len then
        break
      end
      table.insert(rendered, 1, s)
    end
    if after then
      local s = self:_render_buf(after)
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
      table.insert(rendered, 1, self:_render_buf(before))
    end
    if after then
      after.ellipse = true
      after.last = true
      rendered[#rendered + 1] = self:_render_buf(after)
    end
  end
  return table.concat(rendered)
end

function BuffersComp:draw(default_hl, is_focused)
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

return BuffersComp
