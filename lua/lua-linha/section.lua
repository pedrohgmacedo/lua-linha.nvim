--- Section and full statusline/tabline/winbar rendering.
local highlight = require('lua-linha.highlight')
local mode_util = require('lua-linha.utils.mode')

local M = {}

local section_order = { 'a', 'b', 'c', 'x', 'y', 'z' }

---@param comps lua_linha.Component[]
---@param section_letter string
---@param is_focused boolean
---@param global_opts table
---@param mode_suffix? string
---@return string
function M.draw_section(comps, section_letter, is_focused, global_opts, mode_suffix)
  if not comps or #comps == 0 then
    return ''
  end

  local default_hl = highlight.format_highlight(section_letter, is_focused, mode_suffix)
  local parts = {}

  for i = 1, #comps do
    parts[i] = comps[i]:draw(default_hl, is_focused, mode_suffix)
  end

  local last_found = false
  ---@type integer?
  local first_non_empty = nil
  local strip_prev = false

  for i = #parts, 1, -1 do
    local s = parts[i]
    local comp = comps[i]
    if #s > 0 and comp then
      first_non_empty = i
      if not last_found then
        last_found = true
        parts[i] = comp:strip_separator()
        if section_letter < 'c' then
          local sep_left = global_opts.section_separators.left
          if type(comp.options.separator) ~= 'table' and sep_left and sep_left ~= '' then
            parts[i] = parts[i] .. '%Z{' .. sep_left .. '}'
          end
        end
      elseif strip_prev then
        parts[i] = comp:strip_separator()
        strip_prev = false
      end
      if comp.strip_previous_separator or comp:has_custom_bg() then
        strip_prev = true
      end
    end
  end

  if not first_non_empty then
    return ''
  end

  local out = {}
  for i = 1, #parts do
    if #parts[i] > 0 then
      out[#out + 1] = parts[i]
    end
  end
  local body = table.concat(out)
  if #body == 0 then
    return ''
  end

  local left_sep = ''
  if section_letter > 'x' then
    local sep_right = global_opts.section_separators.right
    local first_comp = comps[first_non_empty]
    if first_comp and type(first_comp.options.separator) ~= 'table' and sep_right and sep_right ~= '' then
      left_sep = '%z{' .. sep_right .. '}'
    end
  end

  local starts_with_hl
  if body:sub(1, 3) == '%z{' then
    local z_end = body:find('}', 4, true)
    starts_with_hl = z_end ~= nil and body:sub(z_end + 1, z_end + 2) == '%#'
  else
    starts_with_hl = body:sub(1, 2) == '%#'
  end
  if starts_with_hl then
    return left_sep .. body
  end
  return left_sep .. default_hl .. body
end

-- Compat: `%z{}` / `%Z{}` deferred separator tokens resolve powerline/bubble transitions
-- between adjacent section/component highlights after concatenation (short-circuits when unused).
-- Uses plain `string.find(..., true)` instead of Lua patterns/`gmatch` (NYI in LuaJIT) so
-- powerline resolution stays JIT-compiled and avoids aborting the draw trace.
local function resolve_transitions(str, fill_hl)
  local next_Z = str:find('%Z{', 1, true)
  local next_z = str:find('%z{', 1, true)
  if not next_Z and not next_z then
    return str
  end

  local fill_name = (fill_hl:sub(1, 2) == '%#' and fill_hl:sub(-1) == '#') and fill_hl:sub(3, -2) or 'lualine_c_normal'
  local result = {}
  local rlen = 0
  local cur_hl = fill_name
  local pos = 1
  local len = #str

  while pos <= len do
    local s, is_Z
    if next_Z and (not next_z or next_Z < next_z) then
      s = next_Z
      is_Z = true
    elseif next_z then
      s = next_z
      is_Z = false
    else
      rlen = rlen + 1
      result[rlen] = str:sub(pos)
      break
    end

    local e = str:find('}', s + 3, true)
    if not e then
      rlen = rlen + 1
      result[rlen] = str:sub(pos)
      break
    end

    if s > pos then
      rlen = rlen + 1
      result[rlen] = str:sub(pos, s - 1)
      ---@type number?
      local last_hs = nil
      ---@type number?
      local last_he = nil
      local scan = pos
      while scan < s do
        local h = str:find('%#', scan, true)
        if not h or h >= s then
          break
        end
        local he = str:find('#', h + 2, true)
        if not he or he >= s then
          break
        end
        last_hs = h + 2
        last_he = he - 1
        scan = he + 1
      end
      if last_hs and last_he then
        cur_hl = str:sub(last_hs, last_he)
      end
    end

    local next_hl = fill_name
    if str:sub(e + 1, e + 2) == '%#' then
      local ne = str:find('#', e + 3, true)
      if ne then
        next_hl = str:sub(e + 3, ne - 1)
      end
    end

    local trans_fmt = is_Z
        and highlight.get_transitional_hl_formatted(cur_hl, next_hl)
      or highlight.get_transitional_hl_formatted(next_hl, cur_hl)
    rlen = rlen + 1
    result[rlen] = trans_fmt
    rlen = rlen + 1
    result[rlen] = str:sub(s + 3, e - 1)

    pos = e + 1
    if is_Z then
      next_Z = str:find('%Z{', pos, true)
    else
      next_z = str:find('%z{', pos, true)
    end
  end

  return table.concat(result)
end

--- Render a complete bar from canonical compiled sections (`a..z`).
---@param sections table<string, lua_linha.Component[]>
---@param is_focused boolean
---@param global_opts table
---@param is_winbar? boolean
---@return string
function M.draw_bar(sections, is_focused, global_opts, is_winbar)
  -- Resolve mode suffix once per bar instead of calling `nvim_get_mode()` per section/component.
  local mode_suffix = is_focused and mode_util.get_mode_suffix() or '_inactive'
  local rendered = {}
  for i = 1, #section_order do
    local letter = section_order[i]
    rendered[letter] = M.draw_section(sections[letter], letter, is_focused, global_opts, mode_suffix)
  end

  local fill_hl = highlight.format_highlight('c', is_focused, mode_suffix)
  local left_parts = {}
  local right_parts = {}

  if #rendered.a > 0 then
    left_parts[#left_parts + 1] = rendered.a
  end
  if #rendered.b > 0 then
    left_parts[#left_parts + 1] = rendered.b
  end
  if #rendered.c > 0 then
    left_parts[#left_parts + 1] = '%<' .. rendered.c
  end

  if #rendered.x > 0 then
    right_parts[#right_parts + 1] = rendered.x
  end
  if #rendered.y > 0 then
    right_parts[#right_parts + 1] = rendered.y
  end
  if #rendered.z > 0 then
    right_parts[#right_parts + 1] = rendered.z
  end

  local left = table.concat(left_parts)
  local right = table.concat(right_parts)

  if #left == 0 and #right == 0 then
    if global_opts.always_divide_middle ~= false and not is_winbar then
      return fill_hl .. '%='
    end
    return ''
  end

  local line
  if #right == 0 then
    if global_opts.always_divide_middle ~= false and not is_winbar then
      line = left .. fill_hl .. '%='
    else
      line = left
    end
  elseif #left == 0 then
    line = fill_hl .. '%=' .. right
  else
    line = left .. fill_hl .. '%=' .. right
  end

  return resolve_transitions(line, fill_hl)
end

return M
