--- Test suite for lua-linha.nvim (`nvim --clean --headless --cmd 'set rtp+=.' -l tests/run.lua`).
local api = vim.api
local passed, failed = 0, 0

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    io.write(string.format('  PASS  %s\n', name))
  else
    failed = failed + 1
    io.write(string.format('  FAIL  %s\n        %s\n', name, tostring(err)))
  end
end

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format('%s: expected %q, got %q', msg or 'assert_eq', tostring(expected), tostring(actual)), 2)
  end
end

local function assert_match(actual, pat, msg)
  if not tostring(actual):match(pat) then
    error(string.format('%s: %q did not match %q', msg or 'assert_match', tostring(actual), pat), 2)
  end
end

local function eval_stl(str, maxwidth)
  return api.nvim_eval_statusline(str, { highlights = true, maxwidth = maxwidth or 160 })
end

io.write('lua-linha.nvim test suite\n')

-- 1. Basic setup & native C statusline items (no Lua needed for location/progress)
test('setup produces native %3P and %3l:%-2c and evaluates identically to lualine', function()
  local lualine = require('lualine')
  lualine.setup({
    options = {
      always_divide_middle = false,
      always_show_tabline = false,
      globalstatus = true,
      icons_enabled = true,
      theme = 'auto',
      component_separators = { left = '', right = '' },
      section_separators = { left = '', right = '' },
    },
    extensions = { 'man', 'oil', 'quickfix' },
    sections = {
      lualine_a = { 'mode' },
      lualine_b = {},
      lualine_c = { { 'filename', path = 4 } },
      lualine_x = {
        {
          'macro',
          fmt = function()
            local reg = vim.fn.reg_recording()
            if reg == '' then
              return vim.bo.fileencoding ~= '' and vim.bo.fileencoding or 'utf-8'
            end
            return 'q@' .. reg
          end,
        },
        'filetype',
      },
      lualine_y = { 'progress' },
      lualine_z = { 'searchcount', 'selectioncount', 'location' },
    },
    tabline = {
      lualine_c = {
        {
          'tabs',
          max_length = vim.o.columns,
          mode = 2,
          show_modified_status = false,
          use_mode_colors = false,
          tabs_color = {
            active = 'lualine_a_inactive',
            inactive = 'lualine_c_inactive',
          },
          fmt = function(name, context)
            local bufnr = api.nvim_win_get_buf(api.nvim_tabpage_get_win(context.tabId))
            local ft = vim.bo[bufnr].filetype
            if name == '' or name == '[No Name]' then
              return ft ~= '' and ft or '[No Name]'
            end
            return name
          end,
        },
      },
    },
  })

  local buf = api.nvim_create_buf(true, false)
  local lines = {}
  for i = 1, 200 do
    lines[i] = 'line ' .. i
  end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  api.nvim_buf_set_name(buf, '/tmp/dir_a/sample.c')
  vim.bo[buf].filetype = 'c'
  vim.bo[buf].fileencoding = 'utf-8'
  api.nvim_set_current_buf(buf)
  api.nvim_win_set_cursor(0, { 100, 3 })
  lualine.refresh({ force = true })

  assert_match(vim.go.statusline, '%%3P', 'uses C-native progress')
  assert_match(vim.go.statusline, '%%3l:%%%-2c', 'uses C-native location')

  local ev = eval_stl(vim.go.statusline)
  assert_match(ev.str, '^ NORMAL ', 'mode section')
  assert_match(ev.str, 'dir_a/sample%.c', 'filename path=4')
  assert_match(ev.str, 'utf%-8', 'macro fmt fallback')
  assert_match(ev.str, '100:4 ', 'C-evaluated location')

  local tab_ev = eval_stl(vim.go.tabline)
  assert_match(tab_ev.str, '1 sample%.c', 'tabline mode=2')
end)

-- 2. Third-party lualine theme format (`lua/lualine/themes/<name>.lua`)
test('loads third-party lua/lualine/themes/<name>.lua tables cleanly', function()
  package.loaded['lualine.themes.mock_theme'] = {
    normal = {
      a = { fg = '#111111', bg = '#22cc44', gui = 'bold' },
      b = { fg = '#eeeeee', bg = '#333333' },
      c = { fg = '#cccccc', bg = '#222222' },
    },
    insert = {
      a = { fg = '#111111', bg = '#4488ff', gui = 'bold' },
    },
    inactive = {
      a = { fg = '#888888', bg = '#1a1a1a', gui = 'bold' },
      c = { fg = '#777777', bg = '#1a1a1a' },
    },
  }
  require('lualine').setup({ options = { theme = 'mock_theme', globalstatus = true } })
  local hl_a = api.nvim_get_hl(0, { name = 'lualine_a_normal', link = false })
  assert_eq(hl_a.bg, 0x22cc44, 'normal.a bg')
  assert_eq(hl_a.bold, true, 'normal.a bold')
  local hl_ins = api.nvim_get_hl(0, { name = 'lualine_a_insert', link = false })
  assert_eq(hl_ins.bg, 0x4488ff, 'insert.a bg')
  package.loaded['lualine.themes.mock_theme'] = nil
end)

-- 3. Transitional section separators
test('renders transitional highlights for powerline separators', function()
  require('lualine').setup({
    options = {
      theme = 'auto',
      globalstatus = true,
      section_separators = { left = '', right = '' },
      component_separators = { left = '', right = '' },
    },
    sections = {
      lualine_a = { 'mode' },
      lualine_b = { 'encoding' },
      lualine_c = { 'filename' },
      lualine_x = { 'filetype' },
      lualine_y = { 'progress' },
      lualine_z = { 'location' },
    },
  })
  assert_match(vim.go.statusline, 'lualine_transitional_', 'transitional hl generated')
  assert_match(vim.go.statusline, '', 'left separator rendered')
  assert_match(vim.go.statusline, '', 'right separator rendered')
end)

-- 4. Zero statusline/tabline writes during Normal-mode scrolling!
test('200 Normal-mode cursor moves trigger 0 statusline/tabline mutations', function()
  local lualine = require('lualine')
  lualine.setup({
    options = {
      globalstatus = true,
      section_separators = '',
      component_separators = '',
    },
    sections = {
      lualine_a = { 'mode' },
      lualine_c = { { 'filename', path = 4 } },
      lualine_y = { 'progress' },
      lualine_z = { 'searchcount', 'selectioncount', 'location' },
    },
    tabline = {
      lualine_c = { { 'tabs', mode = 2 } },
    },
  })
  vim.cmd('nohlsearch')
  -- Ensure hlsearch is 0.
  local stl_before = vim.go.statusline
  local tal_before = vim.go.tabline
  local opt_writes = 0
  local watch_grp = api.nvim_create_augroup('TestWatchOpt', { clear = true })
  api.nvim_create_autocmd('OptionSet', {
    group = watch_grp,
    pattern = { 'statusline', 'tabline' },
    callback = function()
      opt_writes = opt_writes + 1
    end,
  })

  local t0 = vim.uv.hrtime()
  for row = 1, 200 do
    api.nvim_win_set_cursor(0, { row, 0 })
    api.nvim_exec_autocmds('CursorMoved', { modeline = false })
  end
  local elapsed_ms = (vim.uv.hrtime() - t0) / 1e6
  api.nvim_del_augroup_by_id(watch_grp)

  assert_eq(opt_writes, 0, 'statusline/tabline OptionSet count during scroll')
  assert_eq(vim.go.statusline, stl_before, 'statusline string unchanged')
  assert_eq(vim.go.tabline, tal_before, 'tabline string unchanged')
  if elapsed_ms > 20 then
    error(string.format('200 CursorMoved too slow: %.2f ms', elapsed_ms))
  end
  io.write(string.format('        (200 CursorMoved: %.3f ms, 0 option writes)\n', elapsed_ms))
end)

-- 5. Selectioncount dynamically attaches/detaches LuaLinhaVisual autocmd
test('selectioncount only attaches CursorMoved during visual mode', function()
  local has_vis = function()
    local ok = pcall(api.nvim_get_autocmds, { group = 'LuaLinhaVisual' })
    return ok
  end
  assert_eq(has_vis(), false, 'no visual autocmd in normal mode')
  api.nvim_win_set_cursor(0, { 1, 0 })
  vim.cmd('normal! Vjj')
  api.nvim_exec_autocmds('ModeChanged', { modeline = false })
  assert_eq(has_vis(), true, 'visual autocmd attached in V-LINE')
  local ev = eval_stl(vim.go.statusline)
  assert_match(ev.str, 'V%-LINE', 'mode switched to V-LINE')
  assert_match(ev.str, ' 3 ', 'selectioncount shows 3 lines')
  vim.cmd('normal! \27')
  api.nvim_exec_autocmds('ModeChanged', { modeline = false })
  assert_eq(has_vis(), false, 'visual autocmd detached after leaving visual mode')
end)

-- 6. Searchcount debounced update & clean clear on nohlsearch
test('searchcount updates on active search and clears cleanly', function()
  api.nvim_win_set_cursor(0, { 1, 0 })
  vim.fn.setreg('/', 'line 10')
  vim.o.hlsearch = true
  vim.cmd('normal! n')
  -- Trigger debounced searchcount update via CursorMoved and wait 80ms.
  api.nvim_exec_autocmds('CursorMoved', { modeline = false })
  vim.wait(100, function()
    return vim.go.statusline:find('%[1/') ~= nil
  end)
  assert_match(vim.go.statusline, '%[1/%d+%]', 'searchcount displayed')

  vim.cmd('nohlsearch')
  api.nvim_exec_autocmds('CursorMoved', { modeline = false })
  if vim.go.statusline:find('%[1/') then
    error('searchcount did not clear after nohlsearch: ' .. vim.go.statusline)
  end
end)

-- 7. Diagnostics component
test('diagnostics component updates on DiagnosticChanged', function()
  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = '' },
    sections = { lualine_a = { 'diagnostics' } },
  })
  local ns = api.nvim_create_namespace('test_diag')
  vim.diagnostic.set(ns, 0, {
    { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = 'boom' },
    { lnum = 1, col = 0, severity = vim.diagnostic.severity.WARN, message = 'careful' },
  })
  local ev = eval_stl(vim.go.statusline)
  assert_match(ev.str, 'E:1', 'error count')
  assert_match(ev.str, 'W:1', 'warn count')
  vim.diagnostic.reset(ns, 0)
end)

-- 8. Extensions (quickfix & man)
test('extensions override statusline for matching filetypes', function()
  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = '' },
    extensions = { 'man', 'quickfix' },
    sections = { lualine_a = { 'mode' } },
  })
  local buf = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = 'man'
  require('lualine').refresh({ force = true })
  local ev = eval_stl(vim.go.statusline)
  assert_match(ev.str, 'MAN', 'man extension active')
end)

-- 9. Multiple tabs + tabline fmt context
test('multiple tabs render with active/inactive highlights and custom fmt', function()
  local seen_ids = {}
  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = '' },
    tabline = {
      lualine_c = {
        {
          'tabs',
          mode = 2,
          tabs_color = { active = 'lualine_a_inactive', inactive = 'lualine_c_inactive' },
          fmt = function(name, ctx)
            seen_ids[ctx.tabnr] = ctx.tabId
            return name
          end,
        },
      },
    },
  })
  vim.cmd('tabnew /tmp/second_tab.lua')
  require('lualine').refresh({ place = { 'tabline' }, force = true })
  assert_eq(#api.nvim_list_tabpages(), 2, '2 tabpages')
  assert_eq(type(seen_ids[1]), 'number', 'tab 1 tabId passed to fmt')
  assert_eq(type(seen_ids[2]), 'number', 'tab 2 tabId passed to fmt')
  assert_match(vim.go.tabline, 'lualine_a_inactive', 'active tab hl')
  assert_match(vim.go.tabline, 'lualine_c_inactive', 'inactive tab hl')
  assert_match(eval_stl(vim.go.tabline).str, '2 second_tab%.lua', 'tab 2 rendered')
  vim.cmd('tabclose')
end)

-- 10. hide() and unhide() + direct require('lua-linha') identity
test('hide/unhide and require("lua-linha") == require("lualine") shim', function()
  local linha = require('lua-linha')
  local lualine = require('lualine')
  assert_eq(linha, lualine, 'lualine shim returns lua-linha module')
  linha.hide({ place = { 'statusline' } })
  assert_eq(vim.go.laststatus, 0, 'statusline hidden (laststatus=0)')
  linha.hide({ place = { 'statusline' }, unhide = true })
  assert_eq(vim.go.laststatus, 3, 'statusline restored (laststatus=3)')
end)

-- 11. Component fn(self), diff.source, fg-only separator preservation, and modern extensions
test('fn(self), diff.source, branch b:gitsigns_head, fg-only color, and extensions', function()
  local lr = require('lualine_require')
  assert_eq(lr.require, require, 'lualine_require.require defaults to Lua require')
  assert_eq(type(lr.lazy_require), 'function', 'lualine_require.lazy_require exists')
  local saw_self = false
  vim.b.gitsigns_head = 'feat/fast-scroll'
  require('lualine').setup({
    options = {
      theme = 'auto',
      globalstatus = true,
      component_separators = { left = '', right = '' },
      section_separators = { left = '', right = '' },
      disabled_filetypes = { statusline = { 'dashboard', 'alpha' } },
    },
    sections = {
      lualine_a = { 'mode' },
      lualine_b = { 'branch' },
      lualine_c = {
        {
          function(self)
            saw_self = (type(self) == 'table' and type(self.create_hl) == 'function')
            self.hl_cache = self.hl_cache or {}
            local hl = self.hl_cache.Bold
            if not hl then
              hl = self:create_hl({ fg = '#ffcc00', gui = 'bold' }, 'LV_Bold')
              self.hl_cache.Bold = hl
            end
            return self:format_hl(hl) .. 'pretty/path.lua' .. self:get_default_hl()
          end,
        },
      },
      lualine_x = {
        {
          function()
            return 'fg_only'
          end,
          color = { fg = '#ff8800' },
        },
        {
          'diff',
          symbols = { added = '+', modified = '~', removed = '-' },
          source = function()
            return { added = 3, modified = 2, removed = 1 }
          end,
        },
      },
      lualine_y = { 'progress' },
      lualine_z = { 'location' },
    },
    extensions = { 'neo-tree', 'lazy', 'fzf', 'nvim-tree', 'toggleterm', 'nvim-dap-ui', 'overseer', 'avante' },
  })

  assert_eq(saw_self, true, 'function component receives self')
  local ev = eval_stl(vim.go.statusline)
  assert_match(ev.str, 'feat/fast%-scroll', 'branch reads b:gitsigns_head')
  assert_match(ev.str, 'pretty/path%.lua', 'fn(self) output rendered')
  assert_match(ev.str, '%+3 ~2 %-1', 'diff.source rendered')
  assert_match(ev.str, 'fg_only ', 'fg-only color preserves component separator')
  vim.b.gitsigns_head = nil
end)

-- 12. Raw %= centering, vim var/option components, vim eval functions, bare custom class, and encoding show_bomb
test('%= centering, vim var/option, vim eval func, custom class, and encoding show_bomb', function()
  vim.g.linha_test_dict = { nested = 'hello_dict' }
  vim.cmd([[
    function! LuaLinhaTestVimFn() abort
      return 'from_vim_fn'
    endfunction
  ]])

  local CustomComp = require('lualine.component'):extend()
  function CustomComp:update_status()
    return 'custom_cls'
  end

  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = { left = '', right = '' } },
    sections = {
      lualine_a = { 'g:linha_test_dict.nested' },
      lualine_b = { 'wo:number', CustomComp },
      lualine_c = { '%=', 'LuaLinhaTestVimFn' },
      lualine_x = { { 'encoding', show_bomb = true } },
    },
  })

  vim.wo.number = true
  vim.bo.bomb = true
  vim.bo.fileencoding = 'utf-8'
  require('lualine').refresh({ force = true })

  assert_match(vim.go.statusline, '%%=', 'raw %= is not escaped')
  if vim.go.statusline:find('%%=.*.*from_vim_fn') then
    error('%= should not emit a stray component separator: ' .. vim.go.statusline)
  end
  local ev = eval_stl(vim.go.statusline)
  assert_match(ev.str, 'hello_dict', 'nested g:var rendered')
  assert_match(ev.str, 'true', 'wo:number rendered')
  assert_match(ev.str, 'custom_cls', 'bare custom Component subclass rendered')
  assert_match(ev.str, 'from_vim_fn', 'vim function evaluated')
  assert_match(ev.str, 'utf%-8 %[BOM%]', 'encoding show_bomb rendered')

  vim.bo.bomb = false
  vim.cmd('delfunction LuaLinhaTestVimFn')
  vim.g.linha_test_dict = nil
end)

-- 13. always_divide_middle, compound filetypes, and disabled_filetypes
test('always_divide_middle, compound filetypes, and disabled_filetypes', function()
  require('lualine').setup({
    options = {
      globalstatus = true,
      always_divide_middle = true,
      section_separators = '',
      component_separators = '',
      disabled_filetypes = { statusline = { 'java' } },
    },
    sections = {
      lualine_a = { 'mode' },
      lualine_b = {},
      lualine_c = {},
      lualine_x = {},
      lualine_y = {},
      lualine_z = {},
    },
    extensions = {
      {
        filetypes = { 'special_ft' },
        sections = { lualine_a = { function() return 'EXT_OK' end } },
      },
    },
  })
  assert_match(vim.go.statusline, '%%=', 'always_divide_middle=true appends %= when right side empty')

  local buf = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = 'lua.java'
  assert_eq(require('lualine').statusline(), nil, 'compound filetype disabled_filetypes returns nil')

  vim.bo[buf].filetype = 'lua.special_ft'
  local ext_stl = require('lualine').statusline()
  assert_match(eval_stl(ext_stl).str, 'EXT_OK', 'compound filetype matches extension')

  require('lualine').setup({
    options = { globalstatus = true, always_divide_middle = false, section_separators = '', component_separators = '' },
    sections = {
      lualine_a = { 'mode' },
      lualine_b = {},
      lualine_c = {},
      lualine_x = {},
      lualine_y = {},
      lualine_z = {},
    },
  })
  if vim.go.statusline:find('%%=') then
    error('always_divide_middle=false should omit %= when right side empty: ' .. vim.go.statusline)
  end
end)

-- 14. Buffers (modes 0..4) & Windows components
test('buffers and windows components render cleanly', function()
  local b1 = api.nvim_create_buf(true, false)
  api.nvim_buf_set_name(b1, '/tmp/buf_one.lua')
  local b2 = api.nvim_create_buf(true, false)
  api.nvim_buf_set_name(b2, '/tmp/buf_two.lua')
  api.nvim_set_current_buf(b1)
  api.nvim_set_current_buf(b2)

  require('lualine').setup({
    options = { globalstatus = true, icons_enabled = false, section_separators = '', component_separators = '' },
    tabline = {
      lualine_a = { { 'buffers', mode = 4, max_length = 200 } },
      lualine_z = { { 'windows', mode = 2, max_length = 200 } },
    },
  })
  require('lualine').refresh({ place = { 'tabline' }, force = true })
  local tal = eval_stl(vim.go.tabline).str
  assert_match(tal, 'buf_two%.lua', 'buffers shows active buffer name')
  assert_match(tal, tostring(b2), 'buffers mode=4 shows bufnr')
  assert_match(tal, '1 buf_two%.lua', 'windows mode=2 shows winnr + name')
end)

-- 15. Diagnostics custom sources & diagnostics_color + ColorScheme reload of custom colors
test('diagnostics custom sources/colors and ColorScheme reloads component hls', function()
  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = '' },
    sections = {
      lualine_a = {
        {
          'diagnostics',
          sources = {
            function()
              return { error = 2, warn = 0, info = 5, hint = 0 }
            end,
          },
          diagnostics_color = {
            error = { fg = '#ff0000' },
            info = { fg = '#00aaff' },
          },
        },
      },
      lualine_c = {
        {
          function()
            return 'custom_colored'
          end,
          color = { fg = '#123456' },
        },
      },
    },
  })
  local ev = eval_stl(vim.go.statusline)
  assert_match(ev.str, 'E:2', 'custom diagnostics error')
  assert_match(ev.str, 'I:5', 'custom diagnostics info')
  assert_match(ev.str, 'custom_colored', 'custom colored component rendered')

  -- Trigger ColorScheme and ensure custom component hl is recreated cleanly.
  api.nvim_exec_autocmds('ColorScheme', { modeline = false })
  local ev2 = eval_stl(vim.go.statusline)
  assert_match(ev2.str, 'custom_colored', 'custom colored component survives ColorScheme')
end)

-- 16. utils.extract_color_from_hllist
test('lualine.utils.utils exposes extract_color_from_hllist', function()
  local utils = require('lualine.utils.utils')
  vim.cmd('hi LuaLinhaTestRev guifg=#112233 guibg=#445566 gui=reverse')
  assert_eq(utils.extract_highlight_colors('LuaLinhaTestRev', 'fg'), '#112233', 'extract_highlight_colors preserves fg')
  assert_eq(utils.extract_color_from_hllist('fg', { 'LuaLinhaTestRev' }, '#000000'), '#445566', 'reverse swaps fg->bg')
  assert_eq(utils.extract_color_from_hllist('fg', { 'NonExistentHl' }, '#abcdef'), '#abcdef', 'fallback default')
  vim.cmd('hi clear LuaLinhaTestRev')
end)

-- 17. Function theme, require('lualine.themes.auto'), colors_name fallback, and :set background reload
test('function theme, lualine.themes.auto, colors_name fallback, and background reload', function()
  local hl = require('lua-linha.highlight')

  -- require('lualine.themes.auto') returns a mutable deep copy
  package.loaded['lualine.themes.auto'] = nil
  local auto = require('lualine.themes.auto')
  assert_eq(type(auto.normal), 'table', 'lualine.themes.auto has normal section')
  auto.normal.c.bg = 'NONE'
  package.loaded['lualine.themes.auto'] = nil
  local auto2 = require('lualine.themes.auto')
  assert_eq(auto2.normal.c.bg ~= 'NONE', true, 'mutating lualine.themes.auto does not leak across reloads')

  -- Named theme miss falls back to vim.g.colors_name theme before synthetic auto
  local prev_cs = vim.g.colors_name
  package.loaded['lualine.themes.linha_mock_cs'] = {
    normal = { a = { fg = '#010203', bg = '#040506' }, b = { fg = '#010203', bg = '#040506' }, c = { fg = '#010203', bg = '#040506' } },
  }
  vim.g.colors_name = 'linha_mock_cs'
  local fb_theme = hl.load_theme('nonexistent_theme_xyz', false)
  assert_eq(fb_theme.normal.a.bg, '#040506', 'missing named theme falls back to colors_name theme')
  package.loaded['lualine.themes.linha_mock_cs'] = nil
  vim.g.colors_name = prev_cs

  -- Function theme works in setup() and reloads on :set background=...
  local theme_calls = 0
  local prev_bg = vim.o.background
  require('lualine').setup({
    options = {
      globalstatus = true,
      theme = function()
        theme_calls = theme_calls + 1
        local bg = vim.o.background == 'light' and '#eeeeee' or '#111111'
        return {
          normal = { a = { fg = '#ffffff', bg = bg }, b = { fg = '#ffffff', bg = bg }, c = { fg = '#ffffff', bg = bg } },
        }
      end,
    },
  })
  assert_eq(theme_calls, 1, 'function theme called on setup')
  local toggled = prev_bg == 'dark' and 'light' or 'dark'
  vim.o.background = toggled
  assert_eq(theme_calls >= 2, true, ':set background reloads function theme')
  local expected_bg = toggled == 'light' and '#eeeeee' or '#111111'
  assert_eq(assert(hl.get_lualine_hl('lualine_a_normal')).bg, expected_bg, 'background toggle updates lualine_a_normal bg')
  vim.o.background = prev_bg
end)

-- 18. Lazy components/extensions, DiagnosticChanged buffer gate, LspProgress throttle, surgical splits, ft clearing
test('lazy modules, DiagnosticChanged/LspProgress gating, surgical split redraws, and ft clearing', function()
  local sec = require('lua-linha.section')

  -- Verify unused lazy components and extensions stay unloaded when not configured
  for _, mod in ipairs({
    'lua-linha.extensions',
    'lua-linha.components.buffers',
    'lua-linha.components.windows',
    'lua-linha.components.tabs',
    'lua-linha.components.branch',
    'lua-linha.components.diff',
    'lua-linha.components.diagnostics',
    'lua-linha.components.lsp_status',
  }) do
    package.loaded[mod] = nil
  end
  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = '' },
    sections = { lualine_a = { 'mode' }, lualine_b = {}, lualine_c = { 'filetype' }, lualine_x = {}, lualine_y = {}, lualine_z = {} },
    inactive_sections = { lualine_a = {}, lualine_b = {}, lualine_c = {}, lualine_x = {}, lualine_y = {}, lualine_z = {} },
    tabline = {},
    winbar = {},
    inactive_winbar = {},
    extensions = {},
  })
  assert_eq(package.loaded['lua-linha.extensions'], nil, 'extensions.lua stays unloaded when extensions={}')
  assert_eq(package.loaded['lua-linha.components.buffers'], nil, 'buffers.lua stays unloaded when unused')
  assert_eq(package.loaded['lua-linha.components.diagnostics'], nil, 'diagnostics.lua stays unloaded when unused')

  -- FileType renders once (not twice) and clearing ft='' still updates statusline
  local ft_buf = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(ft_buf)
  local orig_draw = sec.draw_bar
  local draw_calls = 0
  sec.draw_bar = function(...)
    draw_calls = draw_calls + 1
    return orig_draw(...)
  end

  draw_calls = 0
  vim.bo[ft_buf].filetype = 'lua'
  assert_eq(draw_calls, 1, 'setting filetype triggers 1 draw (no OptionSet double-render)')
  assert_match(eval_stl(vim.go.statusline).str, 'lua', 'filetype lua rendered')

  draw_calls = 0
  vim.bo[ft_buf].filetype = ''
  assert_eq(draw_calls, 1, 'clearing filetype="" still refreshes statusline')
  if eval_stl(vim.go.statusline).str:find('lua', 1, true) then
    error('cleared filetype should no longer show lua')
  end

  -- DiagnosticChanged ignores invisible background buffers + LspProgress throttles storms
  sec.draw_bar = orig_draw
  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = '' },
    sections = { lualine_a = { 'mode' }, lualine_b = { 'diagnostics' }, lualine_c = { 'lsp_status' }, lualine_x = {}, lualine_y = {}, lualine_z = {} },
  })
  local bg_buf = api.nvim_create_buf(false, true)
  sec.draw_bar = function(...)
    draw_calls = draw_calls + 1
    return orig_draw(...)
  end

  draw_calls = 0
  api.nvim_exec_autocmds('DiagnosticChanged', { buffer = bg_buf, modeline = false })
  assert_eq(draw_calls, 0, 'DiagnosticChanged on invisible buffer triggers 0 renders')

  api.nvim_exec_autocmds('DiagnosticChanged', { buffer = ft_buf, modeline = false })
  assert_eq(draw_calls, 1, 'DiagnosticChanged on visible buffer triggers 1 render')

  draw_calls = 0
  for _ = 1, 20 do
    api.nvim_exec_autocmds('LspProgress', { modeline = false })
  end
  assert_eq(draw_calls, 1, '20-packet LspProgress storm coalesces to 1 immediate render')

  -- Surgical per-window redraws with 3 splits and globalstatus = false
  sec.draw_bar = orig_draw
  vim.cmd('only')
  vim.cmd('vsplit')
  vim.cmd('vsplit')
  local wins = api.nvim_tabpage_list_wins(0)
  assert_eq(#wins, 3, '3 splits open')
  local w1, w2 = assert(wins[1]), assert(wins[2])
  api.nvim_set_current_win(w1)

  require('lualine').setup({
    options = { globalstatus = false, section_separators = '', component_separators = '' },
    sections = { lualine_a = { 'mode' }, lualine_c = { 'filename' } },
    inactive_sections = { lualine_c = { 'filename' } },
  })
  sec.draw_bar = function(...)
    draw_calls = draw_calls + 1
    return orig_draw(...)
  end

  draw_calls = 0
  api.nvim_exec_autocmds('ModeChanged', { modeline = false })
  assert_eq(draw_calls, 1, 'ModeChanged with 3 splits only redraws focused window')

  draw_calls = 0
  api.nvim_set_current_win(w2)
  -- WinEnter touches only prev+new windows (never untouched 3rd split, no redundant WinLeave draw)
  assert_eq(draw_calls, 2, 'WinEnter with 3 splits redraws only prev + new window')
  assert_match(eval_stl(vim.wo[w2].statusline).str, 'NORMAL', 'new focused split has active statusline')
  if eval_stl(vim.wo[w1].statusline).str:find('NORMAL', 1, true) then
    error('previous split should have switched to inactive statusline')
  end

  sec.draw_bar = orig_draw
  vim.cmd('only')
end)

-- 19. Modified indicator stays in sync across :write (last_mod) and DirChanged/InsertLeave don't double-draw
test('modified indicator updates after write and DirChanged/InsertLeave avoid duplicate draws', function()
  local sec = require('lua-linha.section')
  local tmp = '/tmp/lua_linha_test_mod_' .. vim.fn.getpid() .. '.txt'
  require('lualine').setup({
    options = { globalstatus = true, section_separators = '', component_separators = '' },
    sections = { lualine_a = { 'mode' }, lualine_b = { 'branch' }, lualine_c = { 'filename' } },
  })
  vim.cmd('edit ' .. tmp)
  vim.bo.modified = true
  api.nvim_exec_autocmds('TextChangedI', { buffer = 0, modeline = false })
  assert_match(eval_stl(vim.go.statusline).str, '%[%+%]', '[+] shown on first edit')

  vim.cmd('silent write')
  if eval_stl(vim.go.statusline).str:find('[+]', 1, true) then
    error('[+] should clear after :write')
  end

  vim.bo.modified = true
  api.nvim_exec_autocmds('TextChangedI', { buffer = 0, modeline = false })
  assert_match(eval_stl(vim.go.statusline).str, '%[%+%]', '[+] shown again on edit after :write')
  vim.bo.modified = false
  vim.fn.delete(tmp)

  local orig_draw = sec.draw_bar
  local draw_calls = 0
  sec.draw_bar = function(...)
    draw_calls = draw_calls + 1
    return orig_draw(...)
  end

  draw_calls = 0
  api.nvim_exec_autocmds('DirChanged', { modeline = false })
  assert_eq(draw_calls, 1, 'DirChanged with branch draws once')

  draw_calls = 0
  api.nvim_exec_autocmds('ModeChanged', { modeline = false })
  api.nvim_exec_autocmds('InsertLeave', { modeline = false })
  assert_eq(draw_calls, 1, 'ModeChanged + InsertLeave draws once')

  sec.draw_bar = orig_draw
end)

io.write(string.format('\nResult: %d passed, %d failed\n', passed, failed))
if failed > 0 then
  vim.cmd('cq 1')
end
