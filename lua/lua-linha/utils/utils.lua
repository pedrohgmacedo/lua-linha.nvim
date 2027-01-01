--- Shared utility helpers for lua-linha.nvim.
local api = vim.api

local M = {}

M.path_sep = package.config:sub(1, 1)

---@param str any
---@return string
function M.stl_escape(str)
  if type(str) ~= 'string' then
    return tostring(str or '')
  end
  return (str:gsub('%%', '%%%%'))
end

---@param num integer?
---@return string?
function M.int_to_hex(num)
  if type(num) ~= 'number' then
    return nil
  end
  return string.format('#%06x', num)
end

--- Extract fg/bg/sp/gui attributes from a highlight group via nvim_get_hl.
---@param color_group string
---@param scope? string
---@return any
function M.extract_highlight_colors(color_group, scope)
  if type(color_group) ~= 'string' or color_group == '' then
    return nil
  end
  local ok, hl = pcall(api.nvim_get_hl, 0, { name = color_group, link = false })
  if not ok or type(hl) ~= 'table' or next(hl) == nil then
    return nil
  end
  local res = {
    fg = M.int_to_hex(hl.fg),
    bg = M.int_to_hex(hl.bg),
    sp = M.int_to_hex(hl.sp),
    ctermfg = hl.ctermfg,
    ctermbg = hl.ctermbg,
    bold = hl.bold,
    italic = hl.italic,
    underline = hl.underline,
    undercurl = hl.undercurl,
    strikethrough = hl.strikethrough,
    reverse = hl.reverse,
  }
  if scope then
    return res[scope]
  end
  return res
end

--- Compat: used by third-party components (e.g. nvim-navic, overseer.nvim) and built-in diff highlights.
--- Extract a color attribute from the first matching highlight group in `hllist` (handles `reverse`).
---@param color_part string|string[]
---@param hllist string[]
---@param default? string
---@return string?
function M.extract_color_from_hllist(color_part, hllist, default)
  local parts = type(color_part) == 'table' and color_part or { color_part }
  for _, hl_name in ipairs(hllist) do
    local hl = M.extract_highlight_colors(hl_name)
    if hl then
      for _, part in ipairs(parts) do
        local key = part
        if hl.reverse then
          if part == 'fg' then
            key = 'bg'
          elseif part == 'bg' then
            key = 'fg'
          end
        end
        if hl[key] then
          return hl[key]
        end
      end
    end
  end
  return default
end

---@param path string
---@param sep string
---@param max_len integer
---@return string
function M.shorten_path(path, sep, max_len)
  local len = #path
  if len <= max_len then
    return path
  end
  local segments = vim.split(path, sep, { plain = true })
  for idx = 1, #segments - 1 do
    if len <= max_len then
      break
    end
    local seg = segments[idx]
    if seg and #seg > 1 then
      local shortened = seg:sub(1, vim.startswith(seg, '.') and 2 or 1)
      segments[idx] = shortened
      len = len - (#seg - #shortened)
    end
  end
  return table.concat(segments, sep)
end

---@param path string
---@param sep string
---@return string
function M.filename_and_parent(path, sep)
  local segments = vim.split(path, sep, { plain = true })
  if #segments <= 1 then
    return path
  end
  return segments[#segments - 1] .. sep .. segments[#segments]
end

---@param win integer
---@return boolean
function M.is_floating_win(win)
  -- Neovim's win_config_ret stub omits `""`, though non-floating windows return `relative == ""`.
  local rel = api.nvim_win_get_config(win).relative --[[@as string]]
  return rel ~= ''
end

---@return boolean
function M.is_focused()
  local actual = vim.g.actual_curwin
  if actual == nil then
    return true
  end
  return tonumber(actual) == api.nvim_get_current_win()
end

---@param str string
---@param padding integer|{left?:integer, right?:integer}|nil
---@return string
function M.apply_padding(str, padding)
  local lp, rp = 1, 1
  if type(padding) == 'number' then
    lp, rp = padding, padding
  elseif type(padding) == 'table' then
    lp = padding.left or 0
    rp = padding.right or 0
  end
  if lp == 0 and rp == 0 then
    return str
  end
  return string.rep(' ', lp) .. str .. string.rep(' ', rp)
end

return M
