--- Base Component class (compatible with lualine.component for third-party components).
local highlight = require('lua-linha.highlight')
local utils = require('lua-linha.utils.utils')

---@class lua_linha.Component
local Component = {}
Component.__index = Component

function Component:extend()
  local cls = {}
  for k, v in pairs(self) do
    if k:sub(1, 2) == '__' then
      cls[k] = v
    end
  end
  cls.__index = cls
  cls.super = self
  setmetatable(cls, {
    __index = self,
    __call = function(c, ...)
      local obj = setmetatable({}, c)
      obj:init(...)
      return obj
    end,
  })
  return cls
end

setmetatable(Component, {
  __call = function(c, ...)
    local obj = setmetatable({}, c)
    obj:init(...)
    return obj
  end,
})

function Component:init(options)
  self.options = options or {}
  self.status = ''
  self.applied_separator = ''
  if self.options.color ~= nil then
    self.color_hl = self:create_hl(self.options.color, self.options.component_name or 'comp')
  end
end

function Component:create_hl(color, tag)
  return highlight.create_component_highlight_group(color, tag, self.options)
end

function Component:format_hl(hl_handle, is_focused)
  return highlight.component_format_highlight(hl_handle, is_focused)
end

function Component:get_default_hl()
  return self.default_hl or highlight.format_highlight(self.options.self.section, self.is_focused)
end

function Component:update_status(_)
  return ''
end

function Component:apply_icon()
  local icon = self.options.icon
  if not icon or not self.options.icons_enabled then
    return
  end
  local glyph = icon
  local align = 'left'
  local color = nil
  if type(icon) == 'table' then
    glyph = icon[1] or ''
    align = icon.align or 'left'
    color = icon.color
  end
  if glyph == '' then
    return
  end
  if color then
    if not self._icon_hl then
      self._icon_hl = self:create_hl(color, 'icon')
    end
    glyph = self:format_hl(self._icon_hl, self.is_focused) .. glyph .. self:get_default_hl()
  end
  if align == 'right' then
    self.status = self.status .. ' ' .. glyph
  else
    self.status = glyph .. ' ' .. self.status
  end
end

function Component:apply_padding()
  self.status = utils.apply_padding(self.status, self.options.padding)
end

function Component:apply_highlights(default_hl)
  if self.color_hl then
    self.status = self:format_hl(self.color_hl, self.is_focused) .. self.status .. default_hl
  end
end

function Component:apply_separator()
  local sep = self.options.separator
  if type(sep) == 'table' then
    return
  end
  if sep == nil then
    local sec = self.options.self.section
    if sec < 'x' then
      sep = self.options.component_separators and self.options.component_separators.left or ''
    else
      sep = self.options.component_separators and self.options.component_separators.right or ''
    end
  end
  if sep and sep ~= '' then
    self.applied_separator = sep
    self.status = self.status .. sep
  end
end

function Component:apply_section_separators()
  local sep = self.options.separator
  if type(sep) ~= 'table' then
    return
  end
  if sep.left and sep.left ~= '' then
    self.status = '%z{' .. sep.left .. '}' .. self.status
    self.strip_previous_separator = true
  end
  if sep.right and sep.right ~= '' then
    self.status = self.status .. '%Z{' .. sep.right .. '}'
  end
end

function Component:strip_separator()
  if self.applied_separator and self.applied_separator ~= '' then
    local slen = #self.applied_separator
    if self.status:sub(-slen) == self.applied_separator then
      self.status = self.status:sub(1, -slen - 1)
    end
    self.applied_separator = ''
  end
  return self.status
end

function Component:draw(default_hl, is_focused)
  self.status = ''
  self.applied_separator = ''
  self.default_hl = default_hl
  self.is_focused = is_focused

  if self.options.cond ~= nil and self.options.cond() ~= true then
    return ''
  end

  local raw = self:update_status(is_focused)
  if raw == nil then
    raw = ''
  elseif type(raw) ~= 'string' then
    raw = tostring(raw)
  end

  if self.options.fmt ~= nil then
    raw = self.options.fmt(raw, self) or ''
  end

  if raw == '' and not self.options.draw_empty then
    return ''
  end

  self.status = raw
  self:apply_icon()
  self:apply_padding()
  self:apply_highlights(default_hl)
  self:apply_section_separators()
  self:apply_separator()
  return self.status
end

return Component
