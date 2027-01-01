--- Shared utility helpers for lua-linha.nvim.
local api = vim.api

local M = {}

M.path_sep = package.config:sub(1, 1)

local devicons_tried = false

-- Fast path via `package.loaded` + one-shot `pcall(require)`: avoids repeated
-- runtimepath scans when devicons is absent, while still picking it up if lazy-loaded later.
---@return table?
function M.get_devicons()
  local mod = package.loaded['nvim-web-devicons']
  if type(mod) == 'table' then
    return mod
  end
  if devicons_tried then
    return nil
  end
  devicons_tried = true
  local ok, loaded = pcall(require, 'nvim-web-devicons')
  if ok and type(loaded) == 'table' then
    return loaded
  end
  return nil
end

-- Reverse byte scan instead of `:match()` (NYI in LuaJIT, aborts traces) or `vim.fn.expand`.
---@param path string
---@return string
function M.basename(path)
  local len = #path
  if len == 0 then
    return ''
  end
  local last = path:byte(len)
  if last == 47 or last == 92 then
    return ''
  end
  for i = len - 1, 1, -1 do
    local b = path:byte(i)
    if b == 47 or b == 92 then
      return path:sub(i + 1)
    end
  end
  return path
end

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
  if scope then
    -- Fast path: avoid allocating the full 11-field table and 3x int_to_hex for single-field lookups.
    if scope == 'fg' or scope == 'bg' or scope == 'sp' then
      return M.int_to_hex(hl[scope])
    end
    return hl[scope]
  end
  return {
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
