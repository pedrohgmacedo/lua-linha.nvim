--- lua-linha.nvim: Zero-timer, event-driven drop-in replacement for lualine.nvim (Neovim 0.13+).
local api = vim.api
local cfg_mod = require('lua-linha.config')
local highlight = require('lua-linha.highlight')
local components = require('lua-linha.components')
local section = require('lua-linha.section')
local mode_util = require('lua-linha.utils.mode')
local utils = require('lua-linha.utils.utils')

local M = {}

---@type lua_linha.Config?
local active_cfg = nil
---@type { sections: table<string, lua_linha.Component[]>, inactive_sections: table<string, lua_linha.Component[]>, tabline: table<string, lua_linha.Component[]>, winbar: table<string, lua_linha.Component[]>, inactive_winbar: table<string, lua_linha.Component[]>, extensions: table<string, table?> }
local compiled = {
  sections = {},
  inactive_sections = {},
  tabline = {},
  winbar = {},
  inactive_winbar = {},
  extensions = {},
}
---@type table<string, boolean?>
local features = {}

---@type integer?
local augroup = nil
---@type integer?
local visual_augroup = nil
---@type uv.uv_timer_t?
local search_timer = nil
---@type uv.uv_timer_t?
local lsp_timer = nil
local lsp_pending = false
local last_hlsearch = 0

local hidden = { statusline = false, tabline = false, winbar = false }
local last_focus = {} ---@type table<integer, integer?>
local last_rendered_focus = {} ---@type table<integer, integer?>
local last_stl = {} ---@type table<integer|string, string?>
local last_wb = {} ---@type table<integer, string?>
local last_tal = nil ---@type string?
local last_mod = {} ---@type table<integer, boolean?>

local function has_any_components(sec_tbl)
  if type(sec_tbl) ~= 'table' then
    return false
  end
  for _, list in pairs(sec_tbl) do
    if type(list) == 'table' and #list > 0 then
      return true
    end
  end
  return false
end

local function ft_matches_set(ft, set)
  if not set or not ft or ft == '' then
    return false
  end
  if set[ft] == true then
    return true
  end
  if ft:find('.', 1, true) then
    for part in ft:gmatch('[^.]+') do
      if set[part] == true then
        return true
      end
    end
  end
  return false
end

local function find_extension(ft)
  if not ft or ft == '' then
    return nil
  end
  local ext = compiled.extensions[ft]
  if ext then
    return ext
  end
  if ft:find('.', 1, true) then
    for part in ft:gmatch('[^.]+') do
      ext = compiled.extensions[part]
      if ext then
        return ext
      end
    end
  end
  return nil
end

local function should_ignore_focus(win)
  if not active_cfg then
    return false
  end
  local ig = active_cfg.options.ignore_focus
  if type(ig) == 'function' then
    return api.nvim_win_call(win, function()
      return ig(win)
    end)
  end
  if not api.nvim_win_is_valid(win) then
    return true
  end
  if utils.is_floating_win(win) then
    return true
  end
  local ft = vim.bo[api.nvim_win_get_buf(win)].filetype
  return ft_matches_set(ft, active_cfg.options.ignore_focus_set)
end

local function resolve_focused_win()
  local curwin = api.nvim_get_current_win()
  local curtab = api.nvim_get_current_tabpage()
  if not should_ignore_focus(curwin) then
    last_focus[curtab] = curwin
    return curwin
  end
  local prev = last_focus[curtab]
  if prev and api.nvim_win_is_valid(prev) and not should_ignore_focus(prev) then
    return prev
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(curtab)) do
    if not should_ignore_focus(win) then
      last_focus[curtab] = win
      return win
    end
  end
  last_focus[curtab] = curwin
  return curwin
end

local function is_disabled_ft(win, place)
  if not active_cfg then
    return false
  end
  local df = active_cfg.options.disabled_filetypes_set
  if not df or not df[place] then
    return false
  end
  local ft = vim.bo[api.nvim_win_get_buf(win)].filetype
  return ft_matches_set(ft, df[place])
end

local function get_sections_for_win(win, is_focused, place)
  local ft = vim.bo[api.nvim_win_get_buf(win)].filetype
  local ext = find_extension(ft)
  if place == 'statusline' then
    if ext then
      if is_focused and ext.sections then
        return ext.sections
      elseif not is_focused and ext.inactive_sections then
        return ext.inactive_sections
      elseif ext.sections then
        return ext.sections
      end
    end
    return is_focused and compiled.sections or compiled.inactive_sections
  elseif place == 'winbar' then
    if ext then
      if is_focused and ext.winbar then
        return ext.winbar
      elseif not is_focused and ext.inactive_winbar then
        return ext.inactive_winbar
      elseif ext.winbar then
        return ext.winbar
      end
    end
    return is_focused and compiled.winbar or compiled.inactive_winbar
  end
  return compiled.tabline
end

---@param focused? boolean
---@return string?
function M.statusline(focused)
  if not active_cfg or hidden.statusline then
    return ''
  end
  local win = api.nvim_get_current_win()
  if is_disabled_ft(win, 'statusline') then
    return nil
  end
  local is_focused
  if focused ~= nil then
    is_focused = focused
  else
    local focused_win = vim.g.actual_curwin or win
    is_focused = active_cfg.options.globalstatus or (tonumber(focused_win) == win)
  end
  local secs = get_sections_for_win(win, is_focused, 'statusline')
  return section.draw_bar(secs, is_focused, active_cfg.options, false)
end

---@return string
function M.tabline()
  if not active_cfg or hidden.tabline then
    return ''
  end
  return section.draw_bar(compiled.tabline, true, active_cfg.options, false)
end

---@param focused? boolean
---@return string?
function M.winbar(focused)
  if not active_cfg or hidden.winbar then
    return ''
  end
  local win = api.nvim_get_current_win()
  if is_disabled_ft(win, 'winbar') or api.nvim_win_get_height(win) <= 1 then
    return nil
  end
  local is_focused
  if focused ~= nil then
    is_focused = focused
  else
    local focused_win = vim.g.actual_curwin or win
    is_focused = tonumber(focused_win) == win
  end
  local secs = get_sections_for_win(win, is_focused, 'winbar')
  return section.draw_bar(secs, is_focused, active_cfg.options, true)
end

local function target_wins_for_scope(scope)
  if not scope then
    return api.nvim_tabpage_list_wins(0)
  end
  if scope.win then
    return { scope.win }
  end
  if scope.wins then
    return scope.wins
  end
  if scope.buf then
    local matched = {}
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == scope.buf then
        matched[#matched + 1] = win
      end
    end
    return matched
  end
  return api.nvim_tabpage_list_wins(0)
end

local function refresh_statusline(force, scope)
  if not active_cfg or hidden.statusline then
    return
  end
  if not (has_any_components(compiled.sections) or has_any_components(compiled.inactive_sections)) then
    return
  end

  local focused_win = resolve_focused_win()
  if not scope then
    last_rendered_focus[api.nvim_get_current_tabpage()] = focused_win
  end
  local old_actual = vim.g.actual_curwin
  vim.g.actual_curwin = focused_win

  if active_cfg.options.globalstatus then
    if api.nvim_win_is_valid(focused_win) then
      if scope and scope.buf and api.nvim_win_get_buf(focused_win) ~= scope.buf then
        vim.g.actual_curwin = old_actual
        return
      end
      local str = api.nvim_win_call(focused_win, M.statusline)
      if str ~= nil and (force or last_stl.global ~= str) then
        last_stl.global = str
        vim.go.statusline = str
      end
    end
  else
    local wins = target_wins_for_scope(scope)
    for _, win in ipairs(wins) do
      if api.nvim_win_is_valid(win) and not utils.is_floating_win(win) then
        local str = api.nvim_win_call(win, M.statusline)
        if str == nil then
          if last_stl[win] ~= nil then
            last_stl[win] = nil
            vim.wo[win].statusline = ''
          end
        elseif force or last_stl[win] ~= str then
          last_stl[win] = str
          vim.wo[win].statusline = str
        end
      end
    end
  end

  vim.g.actual_curwin = old_actual
end

local function refresh_tabline(force)
  if not active_cfg or hidden.tabline or not has_any_components(compiled.tabline) then
    return
  end
  local str = M.tabline()
  if force or last_tal ~= str then
    last_tal = str
    vim.go.tabline = str
  end
end

local function refresh_winbar(force, scope)
  if not active_cfg or hidden.winbar then
    return
  end
  if not (has_any_components(compiled.winbar) or has_any_components(compiled.inactive_winbar)) then
    return
  end
  local focused_win = resolve_focused_win()
  if not scope then
    last_rendered_focus[api.nvim_get_current_tabpage()] = focused_win
  end
  local old_actual = vim.g.actual_curwin
  vim.g.actual_curwin = focused_win

  local wins = target_wins_for_scope(scope)
  for _, win in ipairs(wins) do
    if api.nvim_win_is_valid(win) and not utils.is_floating_win(win) then
      local str = api.nvim_win_call(win, M.winbar)
      if str == nil then
        if last_wb[win] ~= nil then
          last_wb[win] = nil
          vim.wo[win].winbar = ''
        end
      elseif force or last_wb[win] ~= str then
        last_wb[win] = str
        vim.wo[win].winbar = str
      end
    end
  end

  vim.g.actual_curwin = old_actual
end

---@param opts? { place?: string[], force?: boolean, scope?: string }
function M.refresh(opts)
  if not active_cfg then
    return
  end
  opts = opts or {}
  local places = opts.place or { 'statusline', 'tabline', 'winbar' }
  local force = opts.force == true
  for _, p in ipairs(places) do
    if p == 'statusline' then
      refresh_statusline(force)
    elseif p == 'tabline' then
      refresh_tabline(force)
    elseif p == 'winbar' then
      refresh_winbar(force)
    end
  end
end

local function stop_search_timer()
  if search_timer then
    search_timer:stop()
    if not search_timer:is_closing() then
      search_timer:close()
    end
    search_timer = nil
  end
end

local function stop_lsp_timer()
  lsp_pending = false
  if lsp_timer then
    lsp_timer:stop()
    if not lsp_timer:is_closing() then
      lsp_timer:close()
    end
    lsp_timer = nil
  end
end

local function trigger_lsp_progress_refresh()
  if lsp_timer then
    lsp_pending = true
    return
  end
  refresh_statusline(false, { win = resolve_focused_win() })
  lsp_timer = vim.uv.new_timer()
  if not lsp_timer then
    return
  end
  local function on_cooldown()
    if not lsp_timer then
      return
    end
    if lsp_pending then
      lsp_pending = false
      refresh_statusline(false, { win = resolve_focused_win() })
      if lsp_timer and not lsp_timer:is_closing() then
        lsp_timer:start(100, 0, vim.schedule_wrap(on_cooldown))
      end
    else
      stop_lsp_timer()
    end
  end
  lsp_timer:start(100, 0, vim.schedule_wrap(on_cooldown))
end

local function schedule_searchcount_update()
  if not search_timer then
    search_timer = vim.uv.new_timer()
    if not search_timer then
      return
    end
  end
  search_timer:stop()
  search_timer:start(50, 0, vim.schedule_wrap(function()
    local prev = components.state.searchcount_str
    local cur = components.compute_searchcount()
    if cur ~= prev then
      refresh_statusline(false)
    end
  end))
end

local function sync_visual_autocmd()
  if not features.selectioncount then
    return
  end
  if mode_util.is_visual_mode() then
    if not visual_augroup then
      visual_augroup = api.nvim_create_augroup('LuaLinhaVisual', { clear = true })
      api.nvim_create_autocmd('CursorMoved', {
        group = visual_augroup,
        callback = function()
          refresh_statusline(false, { win = resolve_focused_win() })
        end,
      })
    end
  elseif visual_augroup then
    api.nvim_del_augroup_by_id(visual_augroup)
    visual_augroup = nil
  end
end

local function setup_autocmds()
  if augroup then
    api.nvim_del_augroup_by_id(augroup)
    augroup = nil
  end
  if visual_augroup then
    api.nvim_del_augroup_by_id(visual_augroup)
    visual_augroup = nil
  end
  stop_search_timer()
  stop_lsp_timer()

  augroup = api.nvim_create_augroup('LuaLinha', { clear = true })

  local function reload_theme()
    if not active_cfg then
      return
    end
    local theme = highlight.load_theme(active_cfg.options.theme, true)
    highlight.create_highlight_groups(theme)
    components.invalidate_hl_caches()
    last_stl = {}
    last_wb = {}
    last_tal = nil
    M.refresh({ force = true })
  end

  api.nvim_create_autocmd('ColorScheme', {
    group = augroup,
    callback = reload_theme,
  })

  api.nvim_create_autocmd('OptionSet', {
    group = augroup,
    pattern = 'background',
    callback = reload_theme,
  })

  local has_stl = has_any_components(compiled.sections) or has_any_components(compiled.inactive_sections)
  local has_wb = has_any_components(compiled.winbar) or has_any_components(compiled.inactive_winbar)
  local has_tal = has_any_components(compiled.tabline)

  if has_stl or has_wb then
    local function refresh_bars(scope)
      if has_stl then
        refresh_statusline(false, scope)
      end
      if has_wb then
        refresh_winbar(false, scope)
      end
    end

    api.nvim_create_autocmd({ 'SessionLoadPost', 'DirChanged', 'VimResized' }, {
      group = augroup,
      callback = function(ev)
        -- Invalidate branch cache before drawing so DirChanged does 1 fresh draw (not 2).
        if ev.event == 'DirChanged' and features.branch then
          components.invalidate_branch_cache()
        end
        refresh_bars(nil)
      end,
    })

    api.nvim_create_autocmd({
      'BufEnter',
      'BufWinEnter',
      'BufWritePost',
      'BufFilePost',
      'FileType',
      'FileChangedShellPost',
    }, {
      group = augroup,
      callback = function(ev)
        local buf = (ev.buf and ev.buf ~= 0) and ev.buf or api.nvim_get_current_buf()
        -- Keep `last_mod` synced across `:write` so the next edit isn't skipped by TextChanged.
        if ev.event == 'BufWritePost' and api.nvim_buf_is_valid(buf) then
          last_mod[buf] = vim.bo[buf].modified
        end
        refresh_bars({ buf = buf })
      end,
    })

    -- `WinLeave` intentionally omitted: always followed by `WinEnter`, which updates both prev and cur.
    api.nvim_create_autocmd('WinEnter', {
      group = augroup,
      callback = function()
        local curtab = api.nvim_get_current_tabpage()
        local cur = resolve_focused_win()
        local prev = last_rendered_focus[curtab]
        last_rendered_focus[curtab] = cur
        if prev and prev ~= cur then
          refresh_bars({ wins = { prev, cur } })
        else
          refresh_bars({ win = cur })
        end
      end,
    })

    -- `InsertLeave` intentionally omitted: leaving insert always fires `ModeChanged`.
    api.nvim_create_autocmd('RecordingEnter', {
      group = augroup,
      callback = function()
        refresh_bars({ win = resolve_focused_win() })
      end,
    })

    api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
      group = augroup,
      callback = function(ev)
        local mod = vim.bo[ev.buf].modified
        if last_mod[ev.buf] ~= mod then
          last_mod[ev.buf] = mod
          refresh_bars({ buf = ev.buf })
          if has_tal then
            refresh_tabline(false)
          end
        end
      end,
    })

    api.nvim_create_autocmd('RecordingLeave', {
      group = augroup,
      callback = function()
        vim.schedule(function()
          if has_stl then
            refresh_statusline(false, { win = resolve_focused_win() })
          end
        end)
      end,
    })

    api.nvim_create_autocmd('ModeChanged', {
      group = augroup,
      callback = function()
        sync_visual_autocmd()
        refresh_bars({ win = resolve_focused_win() })
        if has_tal and features.tabline_mode_colors then
          refresh_tabline(false)
        end
      end,
    })

    api.nvim_create_autocmd('OptionSet', {
      group = augroup,
      pattern = { 'readonly', 'modifiable', 'modified', 'fileencoding', 'fileformat' },
      callback = function(ev)
        local buf = (ev.buf and ev.buf ~= 0) and ev.buf or api.nvim_get_current_buf()
        if ev.match == 'modified' and api.nvim_buf_is_valid(buf) then
          last_mod[buf] = vim.bo[buf].modified
        end
        refresh_bars({ buf = buf })
      end,
    })

    api.nvim_create_autocmd('WinClosed', {
      group = augroup,
      callback = function(ev)
        local win = tonumber(ev.match)
        if win then
          local wid = math.floor(win)
          last_stl[wid] = nil
          last_wb[wid] = nil
        end
      end,
    })

    api.nvim_create_autocmd({ 'BufDelete', 'BufWipeout' }, {
      group = augroup,
      callback = function(ev)
        last_mod[ev.buf] = nil
      end,
    })

    api.nvim_create_autocmd('TabClosed', {
      group = augroup,
      callback = function()
        for tab in pairs(last_focus) do
          if not api.nvim_tabpage_is_valid(tab) then
            last_focus[tab] = nil
          end
        end
        for tab in pairs(last_rendered_focus) do
          if not api.nvim_tabpage_is_valid(tab) then
            last_rendered_focus[tab] = nil
          end
        end
      end,
    })
  end

  if features.searchcount and has_stl then
    api.nvim_create_autocmd('CmdlineLeave', {
      group = augroup,
      callback = function()
        vim.schedule(function()
          last_hlsearch = vim.v.hlsearch
          local prev = components.state.searchcount_str
          local cur = components.compute_searchcount()
          if cur ~= prev then
            refresh_statusline(false, { win = resolve_focused_win() })
          end
        end)
      end,
    })

    api.nvim_create_autocmd('CursorMoved', {
      group = augroup,
      callback = function()
        local hl = vim.v.hlsearch
        if hl == 0 then
          if last_hlsearch ~= 0 then
            last_hlsearch = 0
            stop_search_timer()
            if components.state.searchcount_str ~= '' then
              components.state.searchcount_str = ''
              refresh_statusline(false, { win = resolve_focused_win() })
            end
          end
          return
        end
        last_hlsearch = 1
        schedule_searchcount_update()
      end,
    })
  end

  if features.diagnostics and (has_stl or has_wb) then
    api.nvim_create_autocmd('DiagnosticChanged', {
      group = augroup,
      callback = function(ev)
        local scope = (not features.diagnostics_workspace and ev.buf and ev.buf ~= 0) and { buf = ev.buf } or nil
        if has_stl then
          refresh_statusline(false, scope)
        end
        if has_wb then
          refresh_winbar(false, scope)
        end
      end,
    })
  end

  if features.lsp_status and (has_stl or has_wb) then
    api.nvim_create_autocmd({ 'LspAttach', 'LspDetach' }, {
      group = augroup,
      callback = function(ev)
        local scope = (ev.buf and ev.buf ~= 0) and { buf = ev.buf } or nil
        if has_stl then
          refresh_statusline(false, scope)
        end
        if has_wb then
          refresh_winbar(false, scope)
        end
      end,
    })

    api.nvim_create_autocmd('LspProgress', {
      group = augroup,
      callback = function()
        if has_stl then
          trigger_lsp_progress_refresh()
        end
      end,
    })
  end

  if features.branch and (has_stl or has_wb) then
    local function any_visible_win_needs_git_head()
      if active_cfg and active_cfg.options.globalstatus then
        local win = resolve_focused_win()
        local head = api.nvim_win_is_valid(win) and vim.b[api.nvim_win_get_buf(win)].gitsigns_head or nil
        return type(head) ~= 'string' or head == ''
      end
      for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
        if api.nvim_win_is_valid(win) and not utils.is_floating_win(win) then
          local head = vim.b[api.nvim_win_get_buf(win)].gitsigns_head
          if type(head) ~= 'string' or head == '' then
            return true
          end
        end
      end
      return false
    end

    api.nvim_create_autocmd({ 'FocusGained', 'ShellCmdPost' }, {
      group = augroup,
      callback = function(ev)
        components.invalidate_branch_cache()
        -- On FocusGained, skip redraw if every visible window already uses async `b:gitsigns_head`.
        if has_stl and (ev.event ~= 'FocusGained' or any_visible_win_needs_git_head()) then
          refresh_statusline(false)
        end
      end,
    })
  end

  if features.diff and (has_stl or has_wb) then
    api.nvim_create_autocmd('User', {
      group = augroup,
      pattern = { 'GitSignsUpdate', 'MiniDiffUpdated' },
      callback = function(ev)
        local buf = (type(ev.data) == 'table' and ev.data.buffer)
          or (type(ev.data) == 'number' and ev.data)
          or ((ev.buf and ev.buf ~= 0) and ev.buf or nil)
        local scope = buf and { buf = buf } or nil
        if has_stl then
          refresh_statusline(false, scope)
        end
      end,
    })
  end

  if has_tal then
    -- Gate tabline autocmds to only the events needed by configured tabline components
    -- (and omit `TabLeave`, which is always followed by `TabEnter`).
    local tal_has_tabs = false
    local tal_has_buffers = false
    local tal_has_windows = false
    local tal_has_other = false
    for _, list in pairs(compiled.tabline) do
      for i = 1, #list do
        local name = list[i].options and list[i].options.component_name
        if name == 'tabs' then
          tal_has_tabs = true
        elseif name == 'buffers' then
          tal_has_buffers = true
        elseif name == 'windows' then
          tal_has_windows = true
        else
          tal_has_other = true
        end
      end
    end

    local tal_events
    if tal_has_other then
      tal_events = {
        'TabNew',
        'TabClosed',
        'TabEnter',
        'BufAdd',
        'BufDelete',
        'BufWipeout',
        'BufEnter',
        'BufWinEnter',
        'BufWritePost',
        'BufFilePost',
        'WinEnter',
        'WinNew',
        'WinClosed',
        'FileType',
        'VimResized',
      }
    else
      local ev_set = {
        BufEnter = true,
        BufWinEnter = true,
        BufWritePost = true,
        BufFilePost = true,
        FileType = true,
        VimResized = true,
      }
      if tal_has_tabs then
        ev_set.TabNew = true
        ev_set.TabClosed = true
        ev_set.TabEnter = true
        ev_set.WinEnter = true
      end
      if tal_has_buffers then
        ev_set.BufAdd = true
        ev_set.BufDelete = true
        ev_set.BufWipeout = true
      end
      if tal_has_windows then
        ev_set.WinEnter = true
        ev_set.WinNew = true
        ev_set.WinClosed = true
        ev_set.TabEnter = true
      end
      tal_events = {}
      for ev_name in pairs(ev_set) do
        tal_events[#tal_events + 1] = ev_name
      end
    end

    api.nvim_create_autocmd(tal_events, {
      group = augroup,
      callback = function()
        refresh_tabline(false)
      end,
    })
  end
end

---@param opts? { place?: string[], unhide?: boolean }
function M.hide(opts)
  opts = opts or {}
  local places = opts.place or { 'statusline', 'tabline', 'winbar' }
  local hide_flag = not opts.unhide
  for _, p in ipairs(places) do
    hidden[p] = hide_flag
    if hide_flag then
      if p == 'statusline' then
        vim.go.laststatus = 0
        last_stl = {}
      elseif p == 'tabline' then
        vim.go.tabline = ''
        vim.go.showtabline = 0
        last_tal = nil
      elseif p == 'winbar' then
        for _, win in ipairs(api.nvim_list_wins()) do
          if api.nvim_win_is_valid(win) then
            vim.wo[win].winbar = ''
          end
        end
        last_wb = {}
      end
    end
  end
  if not hide_flag and active_cfg then
    if has_any_components(compiled.sections) or has_any_components(compiled.inactive_sections) then
      vim.go.laststatus = active_cfg.options.globalstatus and 3 or 2
    end
    if has_any_components(compiled.tabline) then
      vim.go.showtabline = active_cfg.options.always_show_tabline and 2 or 1
    end
    M.refresh({ place = places, force = true })
  end
end

---@return lua_linha.Config?
function M.get_config()
  return active_cfg and vim.deepcopy(active_cfg) or nil
end

---@param user_cfg? table
function M.setup(user_cfg)
  active_cfg = cfg_mod.apply(user_cfg)
  features = {}
  hidden = { statusline = false, tabline = false, winbar = false }
  last_stl = {}
  last_wb = {}
  last_tal = nil
  last_mod = {}
  last_rendered_focus = {}

  local theme = highlight.load_theme(active_cfg.options.theme, false)
  highlight.create_highlight_groups(theme)
  components.invalidate_hl_caches()

  compiled.sections = components.compile_sections(active_cfg.sections, active_cfg.options, features)
  compiled.inactive_sections = components.compile_sections(active_cfg.inactive_sections, active_cfg.options, features)
  compiled.tabline = components.compile_sections(active_cfg.tabline, active_cfg.options, features)
  compiled.winbar = components.compile_sections(active_cfg.winbar, active_cfg.options, features)
  compiled.inactive_winbar = components.compile_sections(active_cfg.inactive_winbar, active_cfg.options, features)

  compiled.extensions = {}
  if #active_cfg.extensions > 0 then
    local loaded_exts = require('lua-linha.extensions').load(active_cfg.extensions)
    for ft, ext in pairs(loaded_exts) do
      compiled.extensions[ft] = {
        sections = ext.sections and components.compile_sections(ext.sections, active_cfg.options, features) or nil,
        inactive_sections = ext.inactive_sections
            and components.compile_sections(ext.inactive_sections, active_cfg.options, features)
          or nil,
        winbar = ext.winbar and components.compile_sections(ext.winbar, active_cfg.options, features) or nil,
        inactive_winbar = ext.inactive_winbar
            and components.compile_sections(ext.inactive_winbar, active_cfg.options, features)
          or nil,
      }
    end
  end

  if has_any_components(compiled.sections) or has_any_components(compiled.inactive_sections) then
    vim.go.laststatus = active_cfg.options.globalstatus and 3 or 2
  end
  if has_any_components(compiled.tabline) then
    vim.go.showtabline = active_cfg.options.always_show_tabline and 2 or 1
  end

  setup_autocmds()
  M.refresh({ force = true })
end

return M
