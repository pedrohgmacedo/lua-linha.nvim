# lua-linha.nvim

Zero-timer, event-driven drop-in replacement for `lualine.nvim`, built for Neovim 0.13+.

## Why

Upstream `lualine.nvim` runs a permanent 16 ms polling timer (`62.5×/sec` even at idle), queues both statusline and tabline rebuilds on every `CursorMoved`, and evaluates `location` / `progress` in Lua—causing delayed out-of-phase `&statusline` option mutations and extra screen redraws while scrolling.

`lua-linha.nvim` keeps `lualine`'s config, highlight group names, and third-party theme format (`lua/lualine/themes/<name>.lua`) while eliminating scroll and idle overhead:

- **Zero polling timers:** 0 wakeups/sec at idle.
- **C-native `location` (`%3l:%-2c`) and `progress` (`%3P`):** evaluated by Neovim in C inside the exact same scroll frame—0 Lua calls and 0 extra redraws during scrolling.
- **No `CursorMoved` in Normal mode:** `selectioncount` attaches `CursorMoved` only while in Visual/Select mode; `searchcount` stays dormant when `v:hlsearch == 0` and debounces 50 ms when active.
- **Strict per-surface events:** `tabline` never rebuilds on cursor movement.
- **Drop-in compatible:** exposes `require("lualine").setup(...)`, loads third-party `lua/lualine/themes/*.lua` and `lua/lualine/components/*.lua`, and supports `sections`, `inactive_sections`, `tabline`, `winbar`, and `extensions`.

## Usage

Swap the repo URL in your config (`require("lua-linha").setup(...)` works directly, and a `lua/lualine.lua` compatibility shim keeps existing `require("lualine").setup(...)` configs and third-party `lualine.themes.*` / `lualine.components.*` plugins working unchanged):

```lua
vim.pack.add({
  "https://github.com/nvim-tree/nvim-web-devicons",
  "https://github.com/pedrohgmacedo/lua-linha.nvim",
})

-- require("lualine").setup({ -- also works
require("lua-linha").setup({
  -- accepts lualine_a..z, lua_linha_a..z, or a..z section keys
})
```

## Testing

```sh
make test
```

## License

MIT License — see [LICENSE](LICENSE). Inspired by and API/theme-compatible with [nvim-lualine/lualine.nvim](https://github.com/nvim-lualine/lualine.nvim) (MIT).
