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
  if ctx.is_dir == nil then
    ctx.is_dir = tabline_common.is_dir(ctx.file)
  end
  if ctx.is_dir then
    return (opts.symbols.directory or '') .. ' '
  end
  local devicons = utils.get_devicons()
  if not devicons then
    return ''
  end
  local icon = devicons.get_icon(utils.basename(ctx.file))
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
    -- Populate buffer metadata lazily only for visible items that fit in `max_length`
    -- (keeps cost O(visible) instead of O(all listed buffers) in large sessions).
    if ctx.file == nil then
      ---@type integer
      local b = ctx.bufnr
      local bo = vim.bo[b]
      ctx.file = api.nvim_buf_get_name(b)
      ctx.filetype = bo.filetype
      ctx.buftype = bo.buftype
      ctx.modified = opts.show_modified_status and bo.modified or false
    end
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
  -- Use C-backed `nvim_strwidth` on raw text/separators (avoids `vim.fn.strchars` bridge
  -- and avoids counting `%Z{}` wrapper syntax toward `max_length`).
  ctx.len = api.nvim_strwidth(name)

  local hl = highlight.component_format_highlight(
    self._buf_hls[ctx.current and 'active' or 'inactive'],
    ctx.current,
    self._mode_suffix
  )
  local line = hl .. '%' .. ctx.bufnr .. '@LuaLinhaSwitchBuf@' .. name .. '%T'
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

function BuffersComp:update_status()
  if self._buf_hl_gen ~= highlight.generation then
    self:_build_buf_hls()
  end
  local opts = self.options
  local cur = api.nvim_get_current_buf()
  local alt = vim.fn.bufnr('#')
  local bufs = {}
  local cur_idx = 1
  local all_bufs = api.nvim_list_bufs()
  for i = 1, #all_bufs do
    local b = all_bufs[i]
    if api.nvim_buf_is_loaded(b) and vim.bo[b].buflisted then
      local idx = #bufs + 1
      local is_cur = (b == cur)
      if is_cur then
        cur_idx = idx
      end
      bufs[idx] = {
        bufnr = b,
        buf_index = idx,
        current = is_cur,
        alternate = (b == alt and not is_cur),
      }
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

  local center = self:_render_buf(bufs[cur_idx])
  local left_rev = {}
  local right = {}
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
      left_rev[#left_rev + 1] = s
    end
    if after then
      local s = self:_render_buf(after)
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
      left_rev[#left_rev + 1] = self:_render_buf(before)
    end
    if after then
      after.ellipse = true
      after.last = true
      right[#right + 1] = self:_render_buf(after)
    end
  end
  return tabline_common.join_around(left_rev, center, right)
end

function BuffersComp:draw(default_hl, is_focused, mode_suffix)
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

return BuffersComp
