-- Compat: don't crash consumers working around upstream lualine's require anti-pattern
-- (e.g. LazyVim's `require("lualine_require").require = require` in lua/lazyvim/plugins/ui.lua).
local M = {}

M.require = require

---@param modules table<string, string>
---@return table
function M.lazy_require(modules)
  return setmetatable({}, {
    __index = function(self, key)
      local path = modules[key]
      if not path then
        return nil
      end
      local loaded = M.require(path)
      rawset(self, key, loaded)
      return loaded
    end,
  })
end

return M
