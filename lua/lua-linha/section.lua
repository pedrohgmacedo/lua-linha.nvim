--- Section and full statusline/tabline/winbar rendering.
local highlight = require('lua-linha.highlight')

local M = {}

local section_order = { 'a', 'b', 'c', 'x', 'y', 'z' }

---@param comps table[]
---@param section_letter string
---@param is_focused boolean
---@param global_opts table
---@return string
function M.draw_section(comps, section_letter, is_focused, global_opts)
  if not comps or #comps == 0 then
    return ''
  end

  local default_hl = highlight.format_highlight(section_letter, is_focused)
  local parts = {}
  local comp_objs = {}

  for i = 1, #comps do
    local comp = comps[i]
    parts[i] = comp:draw(default_hl, is_focused)
    comp_objs[i] = comp
  end

  local last_found = false
  local first_non_empty = nil
  local strip_prev = false

  for i = #parts, 1, -1 do
    local s = parts[i]
    if #s > 0 then
      first_non_empty = i
      if not last_found then
        last_found = true
        parts[i] = comp_objs[i]:strip_separator()
        if section_letter < 'c' then
          local sep_left = global_opts.section_separators.left
          if type(comp_objs[i].options.separator) ~= 'table' and sep_left and sep_left ~= '' then
            parts[i] = parts[i] .. '%Z{' .. sep_left .. '}'
          end
        end
      elseif strip_prev then
        parts[i] = comp_objs[i]:strip_separator()
        strip_prev = false
      end
      if comp_objs[i].strip_previous_separator or comp_objs[i]:has_custom_bg() then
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
    local first_comp = comp_objs[first_non_empty]
    if type(first_comp.options.separator) ~= 'table' and sep_right and sep_right ~= '' then
      left_sep = '%z{' .. sep_right .. '}'
    end
  end

  local _, z_end = body:find('^%%z{.-}')
  local starts_with_hl = z_end and body:find('^%%#', z_end + 1) or body:find('^%%#')
  if starts_with_hl then
    return left_sep .. body
  end
  return left_sep .. default_hl .. body
end

-- Compat: `%z{}` / `%Z{}` deferred separator tokens resolve powerline/bubble transitions
-- between adjacent section/component highlights after concatenation (short-circuits when unused).
local function resolve_transitions(str, fill_hl)
  if not str:find('%%[Zz]{') then
    return str
  end

  local fill_name = fill_hl:match('^%%#(.-)#$') or 'lualine_c_normal'
  local result = {}
  local cur_hl = fill_name
  local pos = 1
  local len = #str

  while pos <= len do
    local s, e, kind, sep = str:find('%%([Zz]){(.-)}', pos)
    if not s then
      result[#result + 1] = str:sub(pos)
      break
    end

    local chunk = str:sub(pos, s - 1)
    if #chunk > 0 then
      result[#result + 1] = chunk
      for hl_name in chunk:gmatch('%%#(.-)#') do
        cur_hl = hl_name
      end
    end

    local next_hl = str:match('^%%#(.-)#', e + 1) or fill_name
    local trans_hl = kind == 'Z'
        and highlight.get_transitional_hl(cur_hl, next_hl)
      or highlight.get_transitional_hl(next_hl, cur_hl)
    result[#result + 1] = '%#' .. trans_hl .. '#' .. sep
    pos = e + 1
  end

  return table.concat(result)
end

--- Render a complete bar from canonical compiled sections (`a..z`).
---@param sections table<string, table[]>
---@param is_focused boolean
---@param global_opts table
---@param is_winbar? boolean
---@return string
function M.draw_bar(sections, is_focused, global_opts, is_winbar)
  local rendered = {}
  for _, letter in ipairs(section_order) do
    rendered[letter] = M.draw_section(sections[letter], letter, is_focused, global_opts)
  end

  local fill_hl = highlight.format_highlight('c', is_focused)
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
