--- Built-in components optimized for Neovim 0.13 (zero scroll overhead).
local api = vim.api
local Component = require('lua-linha.component')
local cfg_mod = require('lua-linha.config')
local highlight = require('lua-linha.highlight')
local mode_util = require('lua-linha.utils.mode')
local utils = require('lua-linha.utils.utils')

local M = {}

M.state = {
  searchcount_str = '',
  searchcount_opts = { maxcount = 999, timeout = 50 },
  branch_cache = {}, ---@type table<string, string>
  hl_generation = 0,
}

function M.invalidate_hl_caches()
  M.state.hl_generation = M.state.hl_generation + 1
end

function M.invalidate_branch_cache()
  M.state.branch_cache = {}
end

---@return string
function M.compute_searchcount()
  if vim.v.hlsearch == 0 then
    M.state.searchcount_str = ''
    return ''
  end
  local opts = M.state.searchcount_opts
  local ok, res = pcall(vim.fn.searchcount, {
    maxcount = opts.maxcount or 999,
    timeout = opts.timeout or 50,
  })
  if not ok or type(res) ~= 'table' or next(res) == nil or (res.total or 0) == 0 then
    M.state.searchcount_str = ''
    return ''
  end
  local denom = math.min(res.total, opts.maxcount or 999)
  local str = string.format('[%d/%d]', res.current, denom)
  M.state.searchcount_str = str
  return str
end

local function read_git_branch(dir)
  if dir == '' then
    return ''
  end
  local cached = M.state.branch_cache[dir]
  if cached ~= nil then
    return cached
  end

  local git_path = vim.fs.find('.git', { path = dir, upward = true })[1]
  if not git_path then
    M.state.branch_cache[dir] = ''
    return ''
  end

  local head_path
  local stat = vim.uv.fs_stat(git_path)
  if stat and stat.type == 'directory' then
    head_path = git_path .. '/HEAD'
  elseif stat and stat.type == 'file' then
    local f = io.open(git_path, 'r')
    if f then
      local line = f:read('*l') or ''
      f:close()
      local gitdir = line:match('^gitdir:%s*(.+)$')
      if gitdir then
        if not vim.startswith(gitdir, '/') then
          gitdir = vim.fs.dirname(git_path) .. '/' .. gitdir
        end
        head_path = gitdir .. '/HEAD'
      end
    end
  end

  local branch = ''
  if head_path then
    local f = io.open(head_path, 'r')
    if f then
      local head = f:read('*l') or ''
      f:close()
      local ref = head:match('^ref:%s*refs/heads/(.+)$')
      if ref then
        branch = ref
      elseif #head >= 7 then
        branch = head:sub(1, 7)
      end
    end
  end

  M.state.branch_cache[dir] = branch
  return branch
end

local ModeComp = Component:extend()
function ModeComp:update_status()
  return mode_util.get_mode()
end

local LocationComp = Component:extend()
function LocationComp:update_status()
  if self.options.fmt then
    return string.format('%3d:%-2d', vim.fn.line('.'), vim.fn.charcol('.'))
  end
  return '%3l:%-2c'
end

local ProgressComp = Component:extend()
function ProgressComp:update_status()
  if self.options.fmt then
    local cur = vim.fn.line('.')
    local total = vim.fn.line('$')
    if cur == 1 then
      return 'Top'
    elseif cur == total then
      return 'Bot'
    else
      return string.format('%2d%%%%', math.floor(cur / total * 100))
    end
  end
  return '%3P'
end

local FilenameComp = Component:extend()
local filename_defaults = {
  symbols = { modified = '[+]', readonly = '[-]', unnamed = '[No Name]', newfile = '[New]' },
  file_status = true,
  newfile_status = false,
  path = 0,
  shorting_target = 40,
}

function FilenameComp:init(options)
  FilenameComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, filename_defaults)
end

function FilenameComp:update_status()
  local sep = utils.path_sep
  local path_opt = self.options.path
  local data
  if path_opt == 1 then
    data = vim.fn.expand('%:~:.')
  elseif path_opt == 2 then
    data = vim.fn.expand('%:p')
  elseif path_opt == 3 then
    data = vim.fn.expand('%:p:~')
  elseif path_opt == 4 then
    data = utils.filename_and_parent(vim.fn.expand('%:p:~'), sep)
  else
    data = vim.fn.expand('%:t')
  end

  if data == '' then
    data = self.options.symbols.unnamed
  end

  local shorting_target = self.options.shorting_target
  if type(shorting_target) == 'function' then
    shorting_target = shorting_target()
  end
  if shorting_target and shorting_target ~= 0 then
    local winw = self.options.globalstatus and vim.go.columns or api.nvim_win_get_width(0)
    local avail = winw - shorting_target
    if avail > 0 then
      data = utils.shorten_path(data, sep, avail)
    end
  end

  data = utils.stl_escape(data)

  local syms = {}
  if self.options.file_status then
    if vim.bo.modified then
      syms[#syms + 1] = self.options.symbols.modified
    end
    if not vim.bo.modifiable or vim.bo.readonly then
      syms[#syms + 1] = self.options.symbols.readonly
    end
  end
  if self.options.newfile_status then
    local name = vim.fn.expand('%')
    if name ~= '' and not name:match('^%a+://') and vim.bo.buftype == '' and vim.fn.filereadable(name) == 0 then
      syms[#syms + 1] = self.options.symbols.newfile
    end
  end

  if #syms > 0 then
    return data .. ' ' .. table.concat(syms)
  end
  return data
end

local FiletypeComp = Component:extend()
function FiletypeComp:init(options)
  FiletypeComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, { colored = true, icon_only = false })
  self._icon_hl_cache = {}
  self._icon_hl_gen = M.state.hl_generation
end

function FiletypeComp:update_status()
  return utils.stl_escape(vim.bo.filetype or '')
end

function FiletypeComp:apply_icon()
  if not self.options.icons_enabled then
    return
  end
  if self._icon_hl_gen ~= M.state.hl_generation then
    self._icon_hl_cache = {}
    self._icon_hl_gen = M.state.hl_generation
  end

  local ok, devicons = pcall(require, 'nvim-web-devicons')
  if not ok then
    return
  end

  local icon, icon_hl_group = devicons.get_icon(vim.fn.expand('%:t'))
  if icon == nil then
    icon, icon_hl_group = devicons.get_icon_by_filetype(vim.bo.filetype)
  end
  if icon == nil and icon_hl_group == nil then
    icon = ''
    icon_hl_group = 'DevIconDefault'
  end
  if not icon then
    return
  end

  local icon_str = icon .. ' '
  if self.options.colored and icon_hl_group then
    local fg = utils.extract_highlight_colors(icon_hl_group, 'fg')
    if fg then
      local cached = self._icon_hl_cache[icon_hl_group]
      if not cached then
        cached = self:create_hl({ fg = fg }, 'filetype_' .. icon_hl_group)
        self._icon_hl_cache[icon_hl_group] = cached
      end
      icon_str = self:format_hl(cached, self.is_focused) .. icon_str .. self:get_default_hl()
    end
  end

  if self.options.icon_only then
    self.status = icon_str
  elseif type(self.options.icon) == 'table' and self.options.icon.align == 'right' then
    self.status = self.status .. ' ' .. icon_str
  else
    self.status = icon_str .. self.status
  end
end

local EncodingComp = Component:extend()
function EncodingComp:update_status()
  local enc = vim.bo.fileencoding
  return utils.stl_escape(enc ~= '' and enc or vim.go.encoding)
end

local FileformatComp = Component:extend()
local ff_symbols = { unix = '', dos = '', mac = '' }
function FileformatComp:init(options)
  FileformatComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, { symbols = ff_symbols })
end
function FileformatComp:update_status()
  local ff = vim.bo.fileformat
  return (self.options.icons_enabled and self.options.symbols[ff]) or ff
end

local FilesizeComp = Component:extend()
function FilesizeComp:update_status()
  local name = api.nvim_buf_get_name(0)
  if name == '' then
    return ''
  end
  local st = vim.uv.fs_stat(name)
  if not st or not st.size or st.size <= 0 then
    return ''
  end
  local sz = st.size
  local units = { 'b', 'k', 'M', 'G', 'T' }
  local i = 1
  while sz >= 1024 and i < #units do
    sz = sz / 1024
    i = i + 1
  end
  return i == 1 and string.format('%db', sz) or string.format('%.1f%s', sz, units[i])
end

local SearchcountComp = Component:extend()
function SearchcountComp:init(options)
  SearchcountComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, { maxcount = 999, timeout = 50 })
  M.state.searchcount_opts = {
    maxcount = self.options.maxcount,
    timeout = math.min(self.options.timeout, 100),
  }
end
function SearchcountComp:update_status()
  if vim.v.hlsearch == 0 then
    return ''
  end
  return M.state.searchcount_str
end

local SelectioncountComp = Component:extend()
function SelectioncountComp:update_status()
  if not mode_util.is_visual_mode() then
    return ''
  end
  local mode = api.nvim_get_mode().mode
  local l1, c1 = vim.fn.line('v'), vim.fn.col('v')
  local l2, c2 = vim.fn.line('.'), vim.fn.col('.')
  if mode:find('\22') then
    return string.format('%dx%d', math.abs(l1 - l2) + 1, math.abs(c1 - c2) + 1)
  elseif mode:find('V') or l1 ~= l2 then
    return tostring(math.abs(l1 - l2) + 1)
  elseif mode:find('v') then
    return tostring(math.abs(c1 - c2) + 1)
  end
  return ''
end

local BranchComp = Component:extend()
function BranchComp:init(options)
  BranchComp.super.init(self, options)
  if self.options.icon == nil then
    self.options.icon = ''
  end
end
function BranchComp:update_status()
  local name = api.nvim_buf_get_name(0)
  local dir = name ~= '' and vim.fs.dirname(name) or (vim.uv.cwd() or '')
  return utils.stl_escape(read_git_branch(dir))
end

local DiffComp = Component:extend()
function DiffComp:init(options)
  DiffComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, {
    colored = true,
    symbols = { added = '+', modified = '~', removed = '-' },
  })
end
function DiffComp:update_status()
  local gs = vim.b.gitsigns_status_dict or vim.b.minidiff_summary
  if type(gs) ~= 'table' then
    return ''
  end
  local parts = {}
  local a = gs.added or gs.add or 0
  local m = gs.changed or gs.change or 0
  local r = gs.removed or gs.delete or 0
  if a > 0 then
    parts[#parts + 1] = self.options.symbols.added .. a
  end
  if m > 0 then
    parts[#parts + 1] = self.options.symbols.modified .. m
  end
  if r > 0 then
    parts[#parts + 1] = self.options.symbols.removed .. r
  end
  return table.concat(parts, ' ')
end

local DiagnosticsComp = Component:extend()
local diag_defaults = {
  sections = { 'error', 'warn', 'info', 'hint' },
  symbols = { error = 'E:', warn = 'W:', info = 'I:', hint = 'H:' },
  colored = true,
  always_visible = false,
}
local sev_map = {
  error = vim.diagnostic.severity.ERROR,
  warn = vim.diagnostic.severity.WARN,
  info = vim.diagnostic.severity.INFO,
  hint = vim.diagnostic.severity.HINT,
}
local sev_hl_group = {
  error = 'DiagnosticError',
  warn = 'DiagnosticWarn',
  info = 'DiagnosticInfo',
  hint = 'DiagnosticHint',
}

function DiagnosticsComp:init(options)
  DiagnosticsComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, diag_defaults)
  self._sev_hls = {}
  self._sev_hl_gen = M.state.hl_generation
end

function DiagnosticsComp:update_status()
  if self._sev_hl_gen ~= M.state.hl_generation then
    self._sev_hls = {}
    self._sev_hl_gen = M.state.hl_generation
  end
  local counts = vim.diagnostic.count(0)
  local parts = {}
  for _, name in ipairs(self.options.sections) do
    local sev = sev_map[name]
    local n = sev and (counts[sev] or 0) or 0
    if n > 0 or self.options.always_visible then
      local txt = (self.options.symbols[name] or '') .. n
      if self.options.colored then
        local hl = self._sev_hls[name]
        if not hl then
          local fg = utils.extract_highlight_colors(sev_hl_group[name], 'fg')
          if fg then
            hl = self:create_hl({ fg = fg }, 'diag_' .. name)
            self._sev_hls[name] = hl
          end
        end
        if hl then
          txt = self:format_hl(hl, self.is_focused) .. txt .. self:get_default_hl()
        end
      end
      parts[#parts + 1] = txt
    end
  end
  return table.concat(parts, ' ')
end

local LspStatusComp = Component:extend()
function LspStatusComp:init(options)
  LspStatusComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, {
    icon = '',
    symbols = { separator = ' ' },
    ignore_lsp = {},
  })
end
function LspStatusComp:update_status()
  local clients = vim.lsp.get_clients({ bufnr = 0 })
  if #clients == 0 then
    return ''
  end
  local names = {}
  for _, c in ipairs(clients) do
    if not vim.tbl_contains(self.options.ignore_lsp, c.name) then
      names[#names + 1] = c.name
    end
  end
  return table.concat(names, self.options.symbols.separator or ' ')
end

local HostnameComp = Component:extend()
function HostnameComp:update_status()
  return vim.uv.os_gethostname() or ''
end

local DatetimeComp = Component:extend()
function DatetimeComp:init(options)
  DatetimeComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, { style = 'default' })
end
function DatetimeComp:update_status()
  local fmt = self.options.style
  if fmt == 'default' then
    fmt = '%A, %B %d | %H:%M'
  elseif fmt == 'us' then
    fmt = '%m/%d/%Y'
  elseif fmt == 'uk' then
    fmt = '%d/%m/%Y'
  elseif fmt == 'iso' then
    fmt = '%Y-%m-%d'
  end
  return os.date(fmt) --[[@as string]]
end

local TabsComp = Component:extend()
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

local tab_commands_defined = false
local function ensure_tab_commands()
  if tab_commands_defined then
    return
  end
  tab_commands_defined = true
  vim.cmd([[
    function! LuaLinhaSwitchTab(tabnr, mouseclicks, mousebutton, modifiers)
      execute a:tabnr . "tabnext"
    endfunction

    function! LuaLinhaRenameTab(...)
      if a:0 == 1
        let t:tabname = a:1
      else
        unlet! t:tabname
      endif
      lua require('lua-linha').refresh({ place = { 'tabline' }, force = true })
    endfunction

    command! -nargs=? LuaLinhaRenameTab call LuaLinhaRenameTab(<q-args>)
    command! -nargs=? LualineRenameTab call LuaLinhaRenameTab(<q-args>)
  ]])
end

function TabsComp:init(options)
  ensure_tab_commands()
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
  self._tab_hl_gen = M.state.hl_generation
end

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
    local m = vim.split(ctx.file, ' ', { plain = true })[1]:match('term:.*:(%a+)')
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
  return vim.fn.fnamemodify(ctx.file, ':t')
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
  ctx.len = vim.fn.strchars(name)

  local hl = highlight.component_format_highlight(
    self._tab_hls[ctx.current and 'active' or 'inactive'],
    ctx.current
  )
  local line = hl .. '%' .. ctx.tabnr .. '@LuaLinhaSwitchTab@' .. name .. '%T'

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

function TabsComp:update_status()
  if self._tab_hl_gen ~= M.state.hl_generation then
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

  local rendered = { self:_render_tab(tabs[cur_idx]) }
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
      table.insert(rendered, 1, s)
    end
    if after then
      local s = self:_render_tab(after)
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
      table.insert(rendered, 1, self:_render_tab(before))
    end
    if after then
      after.ellipse = true
      after.last = true
      rendered[#rendered + 1] = self:_render_tab(after)
    end
  end

  return table.concat(rendered)
end

function TabsComp:draw(default_hl, is_focused)
  self.status = ''
  self.applied_separator = ''
  self.default_hl = default_hl
  self.is_focused = is_focused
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

local BuffersComp = Component:extend()
function BuffersComp:init(options)
  BuffersComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, {
    mode = 0,
    max_length = 0,
    symbols = { modified = ' ●', alternate_file = '#' },
  })
end
function BuffersComp:update_status()
  local cur = api.nvim_get_current_buf()
  local parts = {}
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) and vim.bo[b].buflisted then
      local name = vim.fn.fnamemodify(api.nvim_buf_get_name(b), ':t')
      if name == '' then
        name = '[No Name]'
      end
      local mod = vim.bo[b].modified and self.options.symbols.modified or ''
      local label = utils.apply_padding(utils.stl_escape(name) .. mod, self.options.padding)
      local hl = highlight.format_highlight(self.options.self.section, b == cur)
      parts[#parts + 1] = hl .. label
    end
  end
  return table.concat(parts)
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
    self:apply_separator()
  end
  return self.status
end

local FunctionComp = Component:extend()
function FunctionComp:update_status()
  local fn = self.options[1]
  local ok, res = pcall(fn)
  if not ok or res == nil then
    return ''
  end
  return tostring(res)
end

local LiteralComp = Component:extend()
function LiteralComp:update_status()
  local name = self.options[1]
  if type(name) ~= 'string' then
    return ''
  end
  if name:match('^[gbtwvl]:') then
    local ok, val = pcall(vim.api.nvim_eval, name)
    if ok and val ~= nil then
      return utils.stl_escape(tostring(val))
    end
    return ''
  end
  return utils.stl_escape(name)
end

local builtin_map = {
  mode = ModeComp,
  filename = FilenameComp,
  filetype = FiletypeComp,
  encoding = EncodingComp,
  fileformat = FileformatComp,
  filesize = FilesizeComp,
  progress = ProgressComp,
  location = LocationComp,
  searchcount = SearchcountComp,
  selectioncount = SelectioncountComp,
  tabs = TabsComp,
  buffers = BuffersComp,
  branch = BranchComp,
  diff = DiffComp,
  diagnostics = DiagnosticsComp,
  lsp_status = LspStatusComp,
  hostname = HostnameComp,
  datetime = DatetimeComp,
}

local function instantiate_component(item, section_letter, global_opts, features)
  local opts = type(item) == 'table' and vim.deepcopy(item) or { item }
  opts.self = { section = section_letter }
  opts.icons_enabled = opts.icons_enabled ~= nil and opts.icons_enabled or global_opts.icons_enabled
  opts.component_separators = opts.component_separators or global_opts.component_separators
  opts.section_separators = opts.section_separators or global_opts.section_separators
  opts.globalstatus = global_opts.globalstatus

  local target = opts[1]
  if type(target) == 'function' then
    opts.component_name = 'function'
    return FunctionComp(opts)
  end

  if type(target) == 'string' then
    opts.component_name = target
    if target == 'selectioncount' then
      features.selectioncount = true
    elseif target == 'searchcount' then
      features.searchcount = true
    elseif target == 'diagnostics' then
      features.diagnostics = true
    elseif target == 'lsp_status' then
      features.lsp_status = true
    elseif target == 'branch' then
      features.branch = true
    elseif target == 'diff' then
      features.diff = true
    elseif target == 'tabs' and opts.use_mode_colors then
      features.tabline_mode_colors = true
    end

    local cls = builtin_map[target]
    if cls then
      return cls(opts)
    end

    for _, prefix in ipairs({ 'lua-linha.components.', 'lualine.components.' }) do
      local ok, ext_comp = pcall(require, prefix .. target)
      if ok then
        if type(ext_comp) == 'table' and type(ext_comp.extend) == 'function' then
          return ext_comp(opts)
        elseif type(ext_comp) == 'function' then
          opts[1] = ext_comp
          return FunctionComp(opts)
        end
      end
    end

    return LiteralComp(opts)
  end

  return LiteralComp(opts)
end

---@param raw_sections table<string, table>?
---@param global_opts table
---@param features table<string, boolean>
---@return table<string, table[]>
function M.compile_sections(raw_sections, global_opts, features)
  local normalized = {}
  cfg_mod.merge_sections(raw_sections, normalized)
  local compiled = {}
  for _, letter in ipairs({ 'a', 'b', 'c', 'x', 'y', 'z' }) do
    local list = normalized[letter]
    if type(list) == 'table' and #list > 0 then
      local out = {}
      for i = 1, #list do
        out[i] = instantiate_component(list[i], letter, global_opts, features)
      end
      compiled[letter] = out
    else
      compiled[letter] = {}
    end
  end
  return compiled
end

return M
