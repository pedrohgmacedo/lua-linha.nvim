--- Zero-subprocess git diff component (reads gitsigns, mini.diff, or custom `source`).
local Component = require('lua-linha.component')
local highlight = require('lua-linha.highlight')
local utils = require('lua-linha.utils.utils')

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

---@class lua_linha.DiffComp : lua_linha.Component
---@field _diff_hls table<string, table?>
---@field _diff_hl_gen integer
local DiffComp = Component:extend()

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

return DiffComp
