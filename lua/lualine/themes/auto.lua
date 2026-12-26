-- Compat: popular transparent-bar configs do `local auto = require('lualine.themes.auto')` and tweak `bg` (e.g. ntk148v/neovim-config).
return vim.deepcopy(require('lua-linha.highlight').load_theme('auto'))
