--- Built-in components optimized for Neovim 0.13 (zero scroll overhead).
local api = vim.api
local Component = require('lua-linha.component')
local cfg_mod = require('lua-linha.config')
local highlight = require('lua-linha.highlight')
local mode_util = require('lua-linha.utils.mode')
local utils = require('lua-linha.utils.utils')

local M = {}

---@type { searchcount_str: string, searchcount_opts: { maxcount: integer, timeout: integer } }
M.state = {
  searchcount_str = '',
  searchcount_opts = { maxcount = 999, timeout = 50 },
}

function M.invalidate_hl_caches()
  -- Component highlight caches track `highlight.generation` directly.
end

function M.invalidate_branch_cache()
  ---@type lua_linha.BranchComp?
  local branch_mod = package.loaded['lua-linha.components.branch']
  if branch_mod and branch_mod.invalidate_cache then
    branch_mod.invalidate_cache()
  end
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

---@class lua_linha.ModeComp : lua_linha.Component
local ModeComp = Component:extend()
function ModeComp:update_status()
  return mode_util.get_mode()
end

-- Always emit C-native statusline items so scrolling triggers zero Lua calls.
---@class lua_linha.LocationComp : lua_linha.Component
local LocationComp = Component:extend()
function LocationComp:update_status()
  return '%3l:%-2c'
end

---@class lua_linha.ProgressComp : lua_linha.Component
local ProgressComp = Component:extend()
function ProgressComp:update_status()
  return '%3P'
end

---@class lua_linha.FilenameComp : lua_linha.Component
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
  local buf_name = api.nvim_buf_get_name(0)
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
    data = utils.basename(buf_name)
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
      data = utils.shorten_path(data, sep, math.floor(avail))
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
    if buf_name ~= '' and not buf_name:match('^%a+://') and vim.bo.buftype == '' and vim.fn.filereadable(buf_name) == 0 then
      syms[#syms + 1] = self.options.symbols.newfile
    end
  end

  if #syms > 0 then
    return data .. ' ' .. table.concat(syms)
  end
  return data
end

---@class lua_linha.FiletypeComp : lua_linha.Component
---@field _icon_hl_cache table<string, table|false|nil>
---@field _icon_hl_gen integer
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

  local devicons = utils.get_devicons()
  if not devicons then
    return
  end

  local icon, icon_hl_group = devicons.get_icon(utils.basename(api.nvim_buf_get_name(0)))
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
    -- Check hl cache before `extract_highlight_colors` to avoid per-draw `nvim_get_hl` calls.
    local cached = self._icon_hl_cache[icon_hl_group]
    if cached == nil then
      local fg = utils.extract_highlight_colors(icon_hl_group, 'fg')
      cached = fg and self:create_hl({ fg = fg }, 'filetype_' .. icon_hl_group) or false
      self._icon_hl_cache[icon_hl_group] = cached
    end
    if cached then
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

---@class lua_linha.EncodingComp : lua_linha.Component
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

---@class lua_linha.FileformatComp : lua_linha.Component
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

local filesize_units = { 'b', 'k', 'M', 'G', 'T' }

---@class lua_linha.FilesizeComp : lua_linha.Component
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
  ---@type number
  local sz = st.size
  local i = 1
  while sz >= 1024 and i < #filesize_units do
    sz = sz / 1024
    i = i + 1
  end
  return i == 1 and string.format('%db', sz) or string.format('%.1f%s', sz, filesize_units[i])
end

---@class lua_linha.SearchcountComp : lua_linha.Component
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

---@class lua_linha.SelectioncountComp : lua_linha.Component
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

---@class lua_linha.HostnameComp : lua_linha.Component
local HostnameComp = Component:extend()
function HostnameComp:update_status()
  return vim.uv.os_gethostname() or ''
end

---@class lua_linha.DatetimeComp : lua_linha.Component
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

-- Compat: function components receive `self` (e.g. custom highlight helpers like LazyVim's pretty_path).
---@class lua_linha.FunctionComp : lua_linha.Component
---@overload fun(options?: table): lua_linha.Component
local FunctionComp = Component:extend()
function FunctionComp:update_status()
  local fn = self.options[1]
  local ok, res = pcall(fn, self)
  if not ok or res == nil then
    return ''
  end
  return tostring(res)
end

---@class lua_linha.StlComp : lua_linha.Component
---@overload fun(options?: table): lua_linha.Component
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

---@class lua_linha.VimVarComp : lua_linha.Component
---@overload fun(options?: table): lua_linha.Component
local VimVarComp = Component:extend()
function VimVarComp:update_status()
  local expr = self.options[1]
  if type(expr) ~= 'string' then
    return ''
  end
  local scope, key = expr:match('^([gvtwb]?o?):(.+)$')
  if not scope or not key then
    return ''
  end
  local scope_tbl = vim[scope]
  if not scope_tbl then
    return ''
  end
  local val
  if scope == 'o' or scope == 'go' or scope == 'bo' or scope == 'wo' then
    local ok, res = pcall(function()
      return scope_tbl[key]
    end)
    if ok then
      val = res
    end
  else
    local parts = vim.split(key, '.', { plain = true })
    local ok, root = pcall(function()
      return scope_tbl[parts[1]]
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
---@class lua_linha.EvalFuncComp : lua_linha.Component
---@overload fun(options?: table): lua_linha.Component
local EvalFuncComp = Component:extend()
function EvalFuncComp:update_status()
  local expr = self.options[1]
  if type(expr) ~= 'string' or expr == '' then
    return ''
  end
  if vim.fn.exists('*' .. expr) == 1 then
    local ok, res = pcall(vim.call, expr)
    if ok and res ~= nil then
      return utils.stl_escape(tostring(res))
    end
    return ''
  end
  return utils.stl_escape(expr)
end

---@type table<string, lua_linha.Component?>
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
  hostname = HostnameComp,
  datetime = DatetimeComp,
}

---@type table<string, string?>
local lazy_builtins = {
  tabs = 'lua-linha.components.tabs',
  buffers = 'lua-linha.components.buffers',
  windows = 'lua-linha.components.windows',
  branch = 'lua-linha.components.branch',
  diff = 'lua-linha.components.diff',
  diagnostics = 'lua-linha.components.diagnostics',
  lsp_status = 'lua-linha.components.lsp_status',
}

local function instantiate_component(item, section_letter, global_opts, features)
  ---@type table<string, any>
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
    return (target --[[@as lua_linha.Component]])(opts)
  end

  if type(target) == 'string' then
    opts.component_name = target
    if target == 'selectioncount' then
      features.selectioncount = true
    elseif target == 'searchcount' then
      features.searchcount = true
    elseif target == 'diagnostics' then
      features.diagnostics = true
      if type(opts.sources) == 'table' then
        for _, src in ipairs(opts.sources) do
          if src == 'nvim_workspace_diagnostic' or type(src) == 'function' then
            features.diagnostics_workspace = true
            break
          end
        end
      end
    elseif target == 'lsp_status' then
      features.lsp_status = true
    elseif target == 'branch' then
      features.branch = true
    elseif target == 'diff' then
      features.diff = true
    elseif target == 'tabs' then
      features.tabs = true
      if opts.use_mode_colors then
        features.tabline_mode_colors = true
      end
    elseif target == 'buffers' then
      features.buffers = true
      if opts.use_mode_colors then
        features.tabline_mode_colors = true
      end
    elseif target == 'windows' then
      features.windows = true
      if opts.use_mode_colors then
        features.tabline_mode_colors = true
      end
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

    local lazy_mod = lazy_builtins[target]
    if lazy_mod then
      return require(lazy_mod)(opts)
    end

    for _, prefix in ipairs({ 'lua-linha.components.', 'lualine.components.' }) do
      local ok, ext_comp = pcall(require, prefix .. target)
      if ok then
        if type(ext_comp) == 'table' and type(ext_comp.extend) == 'function' then
          return (ext_comp --[[@as lua_linha.Component]])(opts)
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
---@param features table<string, boolean?>
---@return table<string, lua_linha.Component[]>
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
