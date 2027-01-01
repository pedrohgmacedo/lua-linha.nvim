--- Git branch component (reads `b:gitsigns_head`, falls back to cached `.git/HEAD`).
local api = vim.api
local Component = require('lua-linha.component')
local utils = require('lua-linha.utils.utils')

local branch_cache = {} ---@type table<string, string>

local function read_git_branch(dir)
  if dir == '' then
    return ''
  end
  local cached = branch_cache[dir]
  if cached ~= nil then
    return cached
  end

  local git_path = vim.fs.find('.git', { path = dir, upward = true })[1]
  if not git_path then
    branch_cache[dir] = ''
    return ''
  end

  local head_path
  local stat = vim.uv.fs_stat(git_path)
  if stat and stat.type == 'directory' then
    head_path = git_path .. '/HEAD'
  elseif stat and stat.type == 'file' then
    local f = io.open(git_path, 'r')
    if f then
      local line = f:read('*l') or ''
      f:close()
      local gitdir = line:match('^gitdir:%s*(.+)$')
      if gitdir then
        if not vim.startswith(gitdir, '/') then
          gitdir = vim.fs.dirname(git_path) .. '/' .. gitdir
        end
        head_path = gitdir .. '/HEAD'
      end
    end
  end

  local branch = ''
  if head_path then
    local f = io.open(head_path, 'r')
    if f then
      local head = f:read('*l') or ''
      f:close()
      local ref = head:match('^ref:%s*refs/heads/(.+)$')
      if ref then
        branch = ref
      elseif #head >= 7 then
        branch = head:sub(1, 7)
      end
    end
  end

  branch_cache[dir] = branch
  return branch
end

---@class lua_linha.BranchComp : lua_linha.Component
local BranchComp = Component:extend()

function BranchComp.invalidate_cache()
  branch_cache = {}
end

function BranchComp:init(options)
  BranchComp.super.init(self, options)
  if self.options.icon == nil then
    self.options.icon = ''
  end
end

function BranchComp:update_status()
  local head = vim.b.gitsigns_head
  if type(head) == 'string' and head ~= '' then
    return utils.stl_escape(head)
  end
  local name = api.nvim_buf_get_name(0)
  local dir = name ~= '' and vim.fs.dirname(name) or (vim.uv.cwd() or '')
  return utils.stl_escape(read_git_branch(dir))
end

return BranchComp
