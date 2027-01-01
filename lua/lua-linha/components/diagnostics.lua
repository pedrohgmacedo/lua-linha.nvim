--- Diagnostics component backed by Neovim 0.13 `vim.diagnostic.count`.
local Component = require('lua-linha.component')
local highlight = require('lua-linha.highlight')
local utils = require('lua-linha.utils.utils')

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

---@class lua_linha.DiagnosticsComp : lua_linha.Component
---@field _sev_hls table<string, table?>
---@field _sev_hl_gen integer
local DiagnosticsComp = Component:extend()

function DiagnosticsComp:init(options)
  DiagnosticsComp.super.init(self, options)
  self.options = vim.tbl_deep_extend('keep', self.options, diag_defaults)
  self._sev_hls = {}
  self._sev_hl_gen = highlight.generation
end

function DiagnosticsComp:_collect_counts()
  ---@type table<string, number>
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

return DiagnosticsComp
