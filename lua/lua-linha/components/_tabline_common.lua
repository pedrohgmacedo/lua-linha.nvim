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
    return m or vim.fn.fnamemodify(vim.env.SHELL or 'sh', ':t')
  elseif ctx.file == '' then
    return '[No Name]'
  elseif vim.fn.isdirectory(ctx.file) == 1 then
    return vim.fn.fnamemodify(ctx.file, ':p:h:t') .. utils.path_sep
  end
  local name
  if opts.show_filename_only then
    name = vim.fn.fnamemodify(ctx.file, ':t')
  else
    name = vim.fn.pathshorten(vim.fn.fnamemodify(ctx.file, ':~:.'))
  end
  if opts.hide_filename_extension then
    name = vim.fn.fnamemodify(name, ':r')
  end
  return name
end

return M
