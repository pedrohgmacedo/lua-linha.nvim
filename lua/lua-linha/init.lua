--- lua-linha.nvim: Zero-timer, event-driven drop-in replacement for lualine.nvim (Neovim 0.13+).
local api = vim.api
local cfg_mod = require('lua-linha.config')
local highlight = require('lua-linha.highlight')
local components = require('lua-linha.components')
local section = require('lua-linha.section')
local extensions_mod = require('lua-linha.extensions')
local mode_util = require('lua-linha.utils.mode')

local M = {}

local active_cfg = nil
local compiled = {
  sections = {},
  inactive_sections = {},
  tabline = {},
  winbar = {},
  inactive_winbar = {},
  extensions = {},
}
local features = {}

local augroup = nil
local visual_augroup = nil
local search_timer = nil
local last_hlsearch = 0

local hidden = { statusline = false, tabline = false, winbar = false }
local last_focus = {} ---@type table<integer, integer>
local last_stl = {} ---@type table<integer|string, string>
local last_wb = {} ---@type table<integer, string>
local last_tal = nil ---@type string?
local last_mod = {} ---@type table<integer, boolean>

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
  local ig = active_cfg.options.ignore_focus
  if type(ig) == 'function' then
    return api.nvim_win_call(win, function()
      return ig(win)
    end)
  end
  if not api.nvim_win_is_valid(win) then
    return true
  end
  if api.nvim_win_get_config(win).relative ~= '' then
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

local function refresh_statusline(force)
  if not active_cfg or hidden.statusline then
    return
  end
  if not (has_any_components(compiled.sections) or has_any_components(compiled.inactive_sections)) then
    return
  end

  local focused_win = resolve_focused_win()
  local old_actual = vim.g.actual_curwin
  vim.g.actual_curwin = focused_win

  if active_cfg.options.globalstatus then
    if api.nvim_win_is_valid(focused_win) then
      local str = api.nvim_win_call(focused_win, M.statusline)
      if str ~= nil and (force or last_stl.global ~= str) then
        last_stl.global = str
        vim.go.statusline = str
      end
    end
  else
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_win_is_valid(win) and api.nvim_win_get_config(win).relative == '' then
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

local function refresh_winbar(force)
  if not active_cfg or hidden.winbar then
    return
  end
  if not (has_any_components(compiled.winbar) or has_any_components(compiled.inactive_winbar)) then
    return
  end
  local focused_win = resolve_focused_win()
  local old_actual = vim.g.actual_curwin
  vim.g.actual_curwin = focused_win

  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_is_valid(win) and api.nvim_win_get_config(win).relative == '' then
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

local function schedule_searchcount_update()
  if not search_timer then
    search_timer = vim.uv.new_timer()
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
          refresh_statusline(false)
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

  augroup = api.nvim_create_augroup('LuaLinha', { clear = true })

  local function reload_theme()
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
    api.nvim_create_autocmd({
      'BufEnter',
      'WinEnter',
      'WinLeave',
      'BufWinEnter',
      'BufWritePost',
      'BufFilePost',
      'FileType',
      'FileChangedShellPost',
      'SessionLoadPost',
      'DirChanged',
      'VimResized',
      'RecordingEnter',
      'InsertLeave',
    }, {
      group = augroup,
      callback = function()
        if has_stl then
          refresh_statusline(false)
        end
        if has_wb then
          refresh_winbar(false)
        end
      end,
    })

    api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
      group = augroup,
      callback = function(ev)
        local mod = vim.bo[ev.buf].modified
        if last_mod[ev.buf] ~= mod then
          last_mod[ev.buf] = mod
          if has_stl then
            refresh_statusline(false)
          end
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
            refresh_statusline(false)
          end
        end)
      end,
    })

    api.nvim_create_autocmd('ModeChanged', {
      group = augroup,
      callback = function()
        sync_visual_autocmd()
        if has_stl then
          refresh_statusline(false)
        end
        if has_wb then
          refresh_winbar(false)
        end
        if has_tal and features.tabline_mode_colors then
          refresh_tabline(false)
        end
      end,
    })

    api.nvim_create_autocmd('OptionSet', {
      group = augroup,
      pattern = { 'readonly', 'modifiable', 'modified', 'fileencoding', 'fileformat', 'filetype' },
      callback = function()
        if has_stl then
          refresh_statusline(false)
        end
        if has_wb then
          refresh_winbar(false)
        end
      end,
    })

    api.nvim_create_autocmd('WinClosed', {
      group = augroup,
      callback = function(ev)
        local win = tonumber(ev.match)
        if win then
          last_stl[win] = nil
          last_wb[win] = nil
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
            refresh_statusline(false)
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
              refresh_statusline(false)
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
      callback = function()
        if has_stl then
          refresh_statusline(false)
        end
        if has_wb then
          refresh_winbar(false)
        end
      end,
    })
  end

  if features.lsp_status and (has_stl or has_wb) then
    api.nvim_create_autocmd({ 'LspAttach', 'LspDetach', 'LspProgress' }, {
      group = augroup,
      callback = function()
        if has_stl then
          refresh_statusline(false)
        end
      end,
    })
  end

  if features.branch and (has_stl or has_wb) then
    api.nvim_create_autocmd({ 'DirChanged', 'FocusGained', 'ShellCmdPost' }, {
      group = augroup,
      callback = function()
        components.invalidate_branch_cache()
        if has_stl then
          refresh_statusline(false)
        end
      end,
    })
  end

  if features.diff and (has_stl or has_wb) then
    api.nvim_create_autocmd('User', {
      group = augroup,
      pattern = { 'GitSignsUpdate', 'MiniDiffUpdated' },
      callback = function()
        if has_stl then
          refresh_statusline(false)
        end
      end,
    })
  end

  if has_tal then
    api.nvim_create_autocmd({
      'TabNew',
      'TabClosed',
      'TabEnter',
      'TabLeave',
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
    }, {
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

---@return table?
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

  local theme = highlight.load_theme(active_cfg.options.theme, false)
  highlight.create_highlight_groups(theme)
  components.invalidate_hl_caches()

  compiled.sections = components.compile_sections(active_cfg.sections, active_cfg.options, features)
  compiled.inactive_sections = components.compile_sections(active_cfg.inactive_sections, active_cfg.options, features)
  compiled.tabline = components.compile_sections(active_cfg.tabline, active_cfg.options, features)
  compiled.winbar = components.compile_sections(active_cfg.winbar, active_cfg.options, features)
  compiled.inactive_winbar = components.compile_sections(active_cfg.inactive_winbar, active_cfg.options, features)

  compiled.extensions = {}
  local loaded_exts = extensions_mod.load(active_cfg.extensions)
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
