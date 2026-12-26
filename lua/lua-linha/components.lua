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
}

function M.invalidate_hl_caches()
  -- Component highlight caches track `highlight.generation` directly.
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

-- Always emit C-native statusline items so scrolling triggers zero Lua calls.
local LocationComp = Component:extend()
function LocationComp:update_status()
  return '%3l:%-2c'
end

local ProgressComp = Component:extend()
function ProgressComp:update_status()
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
  self._icon_hl_gen = highlight.generation
end

function FiletypeComp:update_status()
  return utils.stl_escape(vim.bo.filetype or '')
end

function FiletypeComp:apply_icon()
  if not self.options.icons_enabled then
    return
  end
  if self._icon_hl_gen ~= highlight.generation then
    self._icon_hl_cache = {}
    self._icon_hl_gen = highlight.generation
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
function EncodingComp:init(options)
  EncodingComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, { show_bomb = false })
end
function EncodingComp:update_status()
  local enc = vim.bo.fileencoding
  local out = enc ~= '' and enc or vim.go.encoding
  if self.options.show_bomb and vim.bo.bomb then
    out = out .. ' [BOM]'
  end
  return utils.stl_escape(out)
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
  local head = vim.b.gitsigns_head
  if type(head) == 'string' and head ~= '' then
    return utils.stl_escape(head)
  end
  local name = api.nvim_buf_get_name(0)
  local dir = name ~= '' and vim.fs.dirname(name) or (vim.uv.cwd() or '')
  return utils.stl_escape(read_git_branch(dir))
end

local DiffComp = Component:extend()
local diff_default_hllist = {
  added = { 'GitSignsAdd', 'GitGutterAdd', 'DiffAdded', 'DiffAdd' },
  modified = { 'GitSignsChange', 'GitGutterChange', 'DiffChanged', 'DiffChange' },
  removed = { 'GitSignsDelete', 'GitGutterDelete', 'DiffRemoved', 'DiffDelete' },
}
local diff_default_fallback = {
  added = '#98c379',
  modified = '#e5c07b',
  removed = '#e06c75',
}

function DiffComp:init(options)
  DiffComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, {
    colored = true,
    symbols = { added = '+', modified = '~', removed = '-' },
  })
  self._diff_hls = {}
  self._diff_hl_gen = highlight.generation
end

function DiffComp:_get_hl(kind)
  if self._diff_hl_gen ~= highlight.generation then
    self._diff_hls = {}
    self._diff_hl_gen = highlight.generation
  end
  local hl = self._diff_hls[kind]
  if hl ~= nil then
    return hl
  end
  local custom = self.options.diff_color and self.options.diff_color[kind]
  local spec
  if type(custom) == 'table' then
    spec = custom
  elseif type(custom) == 'string' then
    local fg = utils.extract_color_from_hllist({ 'fg', 'sp' }, { custom })
    spec = fg and { fg = fg } or custom
  else
    local fg = utils.extract_color_from_hllist({ 'fg', 'sp' }, diff_default_hllist[kind], diff_default_fallback[kind])
    spec = { fg = fg }
  end
  hl = self:create_hl(spec, 'diff_' .. kind)
  self._diff_hls[kind] = hl
  return hl
end

function DiffComp:update_status()
  local gs
  if type(self.options.source) == 'function' then
    local ok, res = pcall(self.options.source)
    if ok and type(res) == 'table' then
      gs = res
    end
  else
    gs = vim.b.gitsigns_status_dict or vim.b.minidiff_summary
  end
  if type(gs) ~= 'table' then
    return ''
  end
  local counts = {
    added = gs.added or gs.add or 0,
    modified = gs.modified or gs.changed or gs.change or 0,
    removed = gs.removed or gs.delete or 0,
  }
  local parts = {}
  for _, kind in ipairs({ 'added', 'modified', 'removed' }) do
    local n = counts[kind]
    if n and n > 0 then
      local txt = (self.options.symbols[kind] or '') .. n
      if self.options.colored then
        local hl = self:_get_hl(kind)
        if hl then
          txt = self:format_hl(hl, self.is_focused) .. txt .. self:get_default_hl()
        end
      end
      parts[#parts + 1] = txt
    end
  end
  return table.concat(parts, ' ')
end

local DiagnosticsComp = Component:extend()
local diag_defaults = {
  sources = { 'nvim_diagnostic' },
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
local sev_hl_groups = {
  error = { 'DiagnosticError', 'ErrorMsg' },
  warn = { 'DiagnosticWarn', 'WarningMsg' },
  info = { 'DiagnosticInfo', 'Normal' },
  hint = { 'DiagnosticHint', 'Comment' },
}

function DiagnosticsComp:init(options)
  DiagnosticsComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, diag_defaults)
  self._sev_hls = {}
  self._sev_hl_gen = highlight.generation
end

function DiagnosticsComp:_collect_counts()
  local totals = { error = 0, warn = 0, info = 0, hint = 0 }
  for _, src in ipairs(self.options.sources or { 'nvim_diagnostic' }) do
    -- Compat: 'nvim_lsp' is a common alias in standard lualine configs for vim.diagnostic.
    if src == 'nvim_diagnostic' or src == 'nvim_lsp' then
      local counts = vim.diagnostic.count(0)
      for name, sev in pairs(sev_map) do
        totals[name] = totals[name] + (counts[sev] or 0)
      end
    elseif src == 'nvim_workspace_diagnostic' then
      local counts = vim.diagnostic.count()
      for name, sev in pairs(sev_map) do
        totals[name] = totals[name] + (counts[sev] or 0)
      end
    elseif type(src) == 'function' then
      local ok, res = pcall(src)
      if ok and type(res) == 'table' then
        for name in pairs(sev_map) do
          if type(res[name]) == 'number' then
            totals[name] = totals[name] + res[name]
          end
        end
      end
    end
  end
  return totals
end

function DiagnosticsComp:_get_sev_hl(name)
  if self._sev_hl_gen ~= highlight.generation then
    self._sev_hls = {}
    self._sev_hl_gen = highlight.generation
  end
  local hl = self._sev_hls[name]
  if hl ~= nil then
    return hl
  end
  local custom = self.options.diagnostics_color and self.options.diagnostics_color[name]
  local spec
  if type(custom) == 'table' then
    spec = custom
  elseif type(custom) == 'string' then
    local fg = utils.extract_color_from_hllist({ 'fg', 'sp' }, { custom })
    spec = fg and { fg = fg } or custom
  else
    local fg = utils.extract_color_from_hllist({ 'fg', 'sp' }, sev_hl_groups[name])
    spec = fg and { fg = fg } or nil
  end
  if spec then
    hl = self:create_hl(spec, 'diagnostics_' .. name)
    self._sev_hls[name] = hl
  end
  return hl
end

function DiagnosticsComp:update_status()
  local totals = self:_collect_counts()
  local parts = {}
  for _, name in ipairs(self.options.sections) do
    local n = totals[name] or 0
    if n > 0 or self.options.always_visible then
      local txt = (self.options.symbols[name] or '') .. n
      if self.options.colored then
        local hl = self:_get_sev_hl(name)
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

-- Neovim's statusline `%@Fn@` click regions require global Vimscript/v:lua function names.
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

    function! LuaLinhaSwitchBuf(bufnr, mouseclicks, mousebutton, modifiers)
      if a:mousebutton == 'm'
        execute "bdelete " . a:bufnr
      else
        execute "buffer " . a:bufnr
      endif
    endfunction

    function! LuaLinhaSwitchWin(winid, mouseclicks, mousebutton, modifiers)
      call win_gotoid(a:winid)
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
  self._tab_hl_gen = highlight.generation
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

function BuffersComp:init(options)
  ensure_tab_commands()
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

local function buf_display_name(ctx, opts)
  if opts.filetype_names and opts.filetype_names[ctx.filetype] then
    return opts.filetype_names[ctx.filetype]
  elseif ctx.buftype == 'help' then
    return 'help:' .. vim.fn.fnamemodify(ctx.file, ':t:r')
  elseif ctx.buftype == 'terminal' then
    local m = vim.split(ctx.file, ' ', { plain = true })[1]:match('term:.*:(%a+)')
    return m or vim.fn.fnamemodify(vim.env.SHELL or 'sh', ':t')
  elseif ctx.file == '' then
    return '[No Name]'
  elseif vim.fn.isdirectory(ctx.file) == 1 then
    return vim.fn.fnamemodify(ctx.file, ':p:h:t') .. utils.path_sep
  end
  local name
  if opts.show_filename_only then
    name = vim.fn.fnamemodify(ctx.file, ':t')
  else
    name = vim.fn.pathshorten(vim.fn.fnamemodify(ctx.file, ':~:.'))
  end
  if opts.hide_filename_extension then
    name = vim.fn.fnamemodify(name, ':r')
  end
  return name
end

local function buf_icon(ctx, opts)
  if not opts.icons_enabled then
    return ''
  end
  if ctx.file ~= '' and vim.fn.isdirectory(ctx.file) == 1 then
    return (opts.symbols.directory or '') .. ' '
  end
  local ok, devicons = pcall(require, 'nvim-web-devicons')
  if not ok then
    return ''
  end
  local icon = devicons.get_icon(vim.fn.fnamemodify(ctx.file, ':t'))
  if not icon then
    icon = devicons.get_icon_by_filetype(ctx.filetype)
  end
  return icon and (icon .. ' ') or '󰈙 '
end

function BuffersComp:_render_buf(ctx)
  local opts = self.options
  local name
  if ctx.ellipse then
    name = '...'
  else
    local alt = ctx.alternate and (opts.symbols.alternate_file or '#') or ''
    local mod = ctx.modified and (opts.symbols.modified or '') or ''
    local disp = utils.stl_escape(buf_display_name(ctx, opts))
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

local WindowsComp = Component:extend()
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

function WindowsComp:init(options)
  ensure_tab_commands()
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
    local disp = utils.stl_escape(buf_display_name(ctx, {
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
    if api.nvim_win_is_valid(winid) and api.nvim_win_get_config(winid).relative == '' then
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

-- Compat: function components receive `self` (e.g. custom highlight helpers like LazyVim's pretty_path).
local FunctionComp = Component:extend()
function FunctionComp:update_status()
  local fn = self.options[1]
  local ok, res = pcall(fn, self)
  if not ok or res == nil then
    return ''
  end
  return tostring(res)
end

local StlComp = Component:extend()
function StlComp:init(options)
  StlComp.super.init(self, options)
  if self.options[1] == '%=' then
    if self.options.padding == nil then
      self.options.padding = 0
    end
    if self.options.separator == nil then
      self.options.separator = ''
    end
  end
end
function StlComp:update_status()
  return tostring(self.options[1] or '')
end

local VimVarComp = Component:extend()
function VimVarComp:update_status()
  local expr = self.options[1]
  if type(expr) ~= 'string' then
    return ''
  end
  local scope, key = expr:match('^([gvtwb]?o?):(.+)$')
  if not scope then
    return ''
  end
  local val
  if scope == 'o' or scope == 'go' or scope == 'bo' or scope == 'wo' then
    local ok, res = pcall(function()
      return vim[scope][key]
    end)
    if ok then
      val = res
    end
  else
    local parts = vim.split(key, '.', { plain = true })
    local ok, root = pcall(function()
      return vim[scope][parts[1]]
    end)
    if ok then
      val = root
      for idx = 2, #parts do
        if type(val) ~= 'table' then
          val = nil
          break
        end
        val = val[parts[idx]]
      end
    end
  end
  if val == nil then
    return ''
  end
  return utils.stl_escape(tostring(val))
end

-- Evaluates Vimscript function names (e.g. 'FugitiveStatusline'); otherwise renders as an escaped literal.
-- Deliberately omits upstream's `loadstring()` Lua-expression eval — use `function() ... end` directly.
local EvalFuncComp = Component:extend()
function EvalFuncComp:update_status()
  local expr = self.options[1]
  if type(expr) ~= 'string' or expr == '' then
    return ''
  end
  if vim.fn.exists('*' .. expr) == 1 then
    local ok, res = pcall(vim.fn[expr])
    if ok and res ~= nil then
      return utils.stl_escape(tostring(res))
    end
    return ''
  end
  return utils.stl_escape(expr)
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
  windows = WindowsComp,
  branch = BranchComp,
  diff = DiffComp,
  diagnostics = DiagnosticsComp,
  lsp_status = LspStatusComp,
  hostname = HostnameComp,
  datetime = DatetimeComp,
}

local function instantiate_component(item, section_letter, global_opts, features)
  local opts
  if type(item) ~= 'table' or type(item.extend) == 'function' then
    opts = { item }
  else
    opts = {}
    for k, v in pairs(item) do
      opts[k] = (k == 1 and type(v) == 'table') and v or vim.deepcopy(v)
    end
  end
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

  if type(target) == 'table' then
    return target(opts)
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
    elseif (target == 'tabs' or target == 'buffers' or target == 'windows') and opts.use_mode_colors then
      features.tabline_mode_colors = true
    end

    if opts.type == 'stl' then
      return StlComp(opts)
    elseif opts.type == 'var' then
      return VimVarComp(opts)
    elseif opts.type == 'vim_fun' then
      return EvalFuncComp(opts)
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

    if target:sub(1, 1) == '%' then
      return StlComp(opts)
    end
    if target:find('^[gvtwb]?o?:') then
      return VimVarComp(opts)
    end
    return EvalFuncComp(opts)
  end

  return StlComp(opts)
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
