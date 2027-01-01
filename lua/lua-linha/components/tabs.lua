--- Tabline `tabs` component.
local api = vim.api
local Component = require('lua-linha.component')
local highlight = require('lua-linha.highlight')
local utils = require('lua-linha.utils.utils')
local tabline_common = require('lua-linha.components._tabline_common')

local tabs_defaults = {
  max_length = 0,
  tab_max_length = 40,
  mode = 0,
  use_mode_colors = false,
  path = 0,
  show_modified_status = true,
  symbols = { modified = '[+]' },
  tabs_color = { active = nil, inactive = nil },
}

local function tab_label(ctx, opts)
  local ok, custom = pcall(api.nvim_tabpage_get_var, ctx.tabId, 'tabname')
  if ok and type(custom) == 'string' and custom ~= '' then
    return utils.stl_escape(custom)
  end
  if ctx.filetype == 'fugitive' then
    return 'fugitive: ' .. vim.fn.fnamemodify(ctx.file, ':h:h:t')
  elseif ctx.buftype == 'help' then
    return 'help:' .. vim.fn.fnamemodify(ctx.file, ':t:r')
  elseif ctx.buftype == 'terminal' then
    local first = ctx.file:match('^[^ ]*')
    local m = first and first:match('term:.*:(%a+)')
    return m or vim.fn.fnamemodify(vim.env.SHELL or 'sh', ':t')
  elseif ctx.file == '' then
    return '[No Name]'
  end
  if opts.path == 1 then
    return vim.fn.fnamemodify(ctx.file, ':~:.')
  elseif opts.path == 2 then
    return vim.fn.fnamemodify(ctx.file, ':p')
  elseif opts.path == 3 then
    return vim.fn.fnamemodify(ctx.file, ':p:~')
  end
  return utils.basename(ctx.file)
end

---@class lua_linha.TabsComp : lua_linha.Component
local TabsComp = Component:extend()

function TabsComp:init(options)
  tabline_common.ensure_tab_commands()
  TabsComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, tabs_defaults)
  self:_build_tab_hls()
end

function TabsComp:_build_tab_hls()
  local sec = self.options.self.section
  local tc = self.options.tabs_color or {}
  local active_spec = tc.active
  if active_spec == nil then
    if self.options.use_mode_colors then
      active_spec = function()
        return highlight.get_section_hl_name(sec, true)
      end
    else
      active_spec = highlight.get_section_hl_name(sec, true)
    end
  end
  local inactive_spec = tc.inactive or highlight.get_section_hl_name(sec, false)
  self._tab_hls = {
    active = self:create_hl(active_spec, 'tabs_active'),
    inactive = self:create_hl(inactive_spec, 'tabs_inactive'),
  }
  self._tab_hl_gen = highlight.generation
end

function TabsComp:_render_tab(ctx)
  local opts = self.options
  local name = tab_label(ctx, opts)
  if opts.tab_max_length and opts.tab_max_length ~= 0 then
    name = utils.shorten_path(name, utils.path_sep, opts.tab_max_length)
  end
  if opts.fmt then
    name = opts.fmt(name or '', ctx) or ''
  end

  if ctx.ellipse then
    name = '...'
  elseif opts.mode == 0 then
    name = tostring(ctx.tabnr) .. ctx.modified_icon
  elseif opts.mode == 1 then
    if ctx.modified_icon ~= '' then
      name = ctx.modified_icon .. ' ' .. name
    end
  else
    name = tostring(ctx.tabnr) .. ctx.modified_icon .. ' ' .. name
  end

  name = utils.apply_padding(name, opts.padding)
  ctx.len = api.nvim_strwidth(name)

  local hl = highlight.component_format_highlight(
    self._tab_hls[ctx.current and 'active' or 'inactive'],
    ctx.current,
    self._mode_suffix
  )
  local line = hl .. '%' .. ctx.tabnr .. '@LuaLinhaSwitchTab@' .. name .. '%T'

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

function TabsComp:update_status()
  if self._tab_hl_gen ~= highlight.generation then
    self:_build_tab_hls()
  end

  local opts = self.options
  local tabpages = api.nvim_list_tabpages()
  local cur_tab = api.nvim_get_current_tabpage()
  local tabs = {}
  local cur_idx = 1

  for nr, tab_id in ipairs(tabpages) do
    local win = api.nvim_tabpage_get_win(tab_id)
    local bufnr = api.nvim_win_get_buf(win)
    local mod_icon = ''
    if opts.show_modified_status then
      for _, w in ipairs(api.nvim_tabpage_list_wins(tab_id)) do
        local b = api.nvim_win_get_buf(w)
        if vim.bo[b].modified then
          mod_icon = opts.symbols.modified or ''
          break
        end
      end
    end
    local ctx = {
      tabnr = nr,
      tabId = tab_id,
      file = utils.stl_escape(api.nvim_buf_get_name(bufnr)),
      filetype = vim.bo[bufnr].filetype,
      buftype = vim.bo[bufnr].buftype,
      modified_icon = mod_icon,
      current = (tab_id == cur_tab),
    }
    if ctx.current then
      cur_idx = nr
    end
    tabs[nr] = ctx
  end

  if #tabs == 0 then
    return ''
  end

  tabs[1].first = true
  tabs[#tabs].last = true
  if tabs[cur_idx - 1] then
    tabs[cur_idx - 1].beforecurrent = true
  end
  if tabs[cur_idx + 1] then
    tabs[cur_idx + 1].aftercurrent = true
  end

  local max_len = opts.max_length
  if type(max_len) == 'function' then
    max_len = max_len(self)
  end
  if not max_len or max_len == 0 then
    max_len = math.floor(vim.go.columns / 3)
  end

  local center = self:_render_tab(tabs[cur_idx])
  local left_rev = {}
  local right = {}
  local total_len = tabs[cur_idx].len
  local i = 0
  local before, after

  while true do
    i = i + 1
    before = tabs[cur_idx - i]
    after = tabs[cur_idx + i]
    if not before and not after then
      break
    end
    if before then
      local s = self:_render_tab(before)
      total_len = total_len + before.len
      if total_len > max_len then
        break
      end
      left_rev[#left_rev + 1] = s
    end
    if after then
      local s = self:_render_tab(after)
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
      left_rev[#left_rev + 1] = self:_render_tab(before)
    end
    if after then
      after.ellipse = true
      after.last = true
      right[#right + 1] = self:_render_tab(after)
    end
  end

  return tabline_common.join_around(left_rev, center, right)
end

function TabsComp:draw(default_hl, is_focused, mode_suffix)
  self.status = ''
  self.applied_separator = ''
  self.default_hl = default_hl
  self.is_focused = is_focused
  self._mode_suffix = mode_suffix
  if self.options.cond ~= nil and self.options.cond() ~= true then
    return ''
  end
  local status = self:update_status()
  if type(status) == 'string' and #status > 0 then
    self.status = status
    self:apply_section_separators()
    self:apply_separator()
  end
  return self.status
end

return TabsComp
