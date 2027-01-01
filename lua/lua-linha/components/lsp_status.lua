--- Active LSP clients component.
local Component = require('lua-linha.component')

---@class lua_linha.LspStatusComp : lua_linha.Component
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

return LspStatusComp
