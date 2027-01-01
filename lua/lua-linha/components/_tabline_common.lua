--- Shared helpers for tabline components (`tabs`, `buffers`, `windows`).
local utils = require('lua-linha.utils.utils')

local M = {}

local tab_commands_defined = false

-- Neovim's statusline `%@Fn@` click regions require global Vimscript/v:lua function names.
function M.ensure_tab_commands()
  if tab_commands_defined then
    return
  end
  tab_commands_defined = true
  vim.cmd([[
    function! LuaLinhaSwitchTab(tabnr, mouseclicks, mousebutton, modifiers)
      execute a:tabnr . "tabnext"
    endfunction

    function! LuaLinhaSwitchBuf(bufnr, mouseclicks, mousebutton, modifiers)
      if a:mousebutton == 'm'
        execute "bdelete " . a:bufnr
      else
        execute "buffer " . a:bufnr
      endif
    endfunction

    function! LuaLinhaSwitchWin(winid, mouseclicks, mousebutton, modifiers)
      call win_gotoid(a:winid)
    endfunction

    function! LuaLinhaRenameTab(...)
      if a:0 == 1
        let t:tabname = a:1
      else
        unlet! t:tabname
      endif
      lua require('lua-linha').refresh({ place = { 'tabline' }, force = true })
    endfunction

    command! -nargs=? LuaLinhaRenameTab call LuaLinhaRenameTab(<q-args>)
    command! -nargs=? LualineRenameTab call LuaLinhaRenameTab(<q-args>)
  ]])
end

-- Uses `vim.uv.fs_stat` instead of `vim.fn.isdirectory` and is cached on `ctx.is_dir`
-- so `buf_display_name` and `buf_icon` share a single stat per visible buffer.
---@param path string
---@return boolean
function M.is_dir(path)
  if path == '' then
    return false
  end
  local st = vim.uv.fs_stat(path)
  return st ~= nil and st.type == 'directory'
end

-- O(k) merge around the active item, replacing O(k^2) `table.insert(t, 1, s)` prepends.
---@param left_rev string[]
---@param center string
---@param right string[]
---@return string
function M.join_around(left_rev, center, right)
  local out = {}
  local n = 0
  for i = #left_rev, 1, -1 do
    n = n + 1
    out[n] = left_rev[i]
  end
  n = n + 1
  out[n] = center
  for i = 1, #right do
    n = n + 1
    out[n] = right[i]
  end
  return table.concat(out)
end

---@param ctx table
---@param opts table
---@return string
function M.buf_display_name(ctx, opts)
  if opts.filetype_names and opts.filetype_names[ctx.filetype] then
    return opts.filetype_names[ctx.filetype]
  elseif ctx.buftype == 'help' then
    return 'help:' .. vim.fn.fnamemodify(ctx.file, ':t:r')
  elseif ctx.buftype == 'terminal' then
    local first = ctx.file:match('^[^ ]*')
    local m = first and first:match('term:.*:(%a+)')
    return m or utils.basename(vim.env.SHELL or 'sh')
  elseif ctx.file == '' then
    return '[No Name]'
  end
  if ctx.is_dir == nil then
    ctx.is_dir = M.is_dir(ctx.file)
  end
  if ctx.is_dir then
    return vim.fn.fnamemodify(ctx.file, ':p:h:t') .. utils.path_sep
  end
  local name
  if opts.show_filename_only then
    name = utils.basename(ctx.file)
  else
    name = vim.fn.pathshorten(vim.fn.fnamemodify(ctx.file, ':~:.'))
  end
  if opts.hide_filename_extension then
    name = name:match('^(.+)%.[^.]+$') or name
  end
  return name
end

return M
