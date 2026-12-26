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

local function eval_stl(str)
  return api.nvim_eval_statusline(str, { highlights = true })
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

io.write(string.format('\nResult: %d passed, %d failed\n', passed, failed))
if failed > 0 then
  vim.cmd('cq 1')
end
