-- Review everything a range of commits changed: a tree picker of the files the
-- range touched, neo-tree's Git tab filtered to them, and the changed lines
-- marked in GitSignsCommit (see user.gitsigns_commit_base) in every buffer you
-- open while the review is on, however you open it.

local commit_base = require('user.gitsigns_commit_base')

local M = {}

-- `git hash-object -t tree /dev/null`: the base of a range starting at the root commit.
local EMPTY_TREE = '4b825dc642cb6eb9a060e54bf8d69288fbee4904'

---@class user.GitReview
---@field base string
---@field tip string
---@field root string
---@field blocks snacks.picker.diff.Block[]
---@field files table<string, true> absolute paths the range changed

---@type user.GitReview?
local review = nil

local augroup = vim.api.nvim_create_augroup('user_git_review', { clear = true })

local function git(cwd, args)
  local res = vim.system(vim.list_extend({ 'git', '--no-pager' }, args), { cwd = cwd, text = true }):wait()
  return res.code == 0 and res.stdout or nil
end

local function range_label()
  return review.base:sub(1, 8) .. '..' .. (review.tip == 'HEAD' and 'HEAD' or review.tip:sub(1, 8))
end

local function mark(buf)
  if not review or vim.b[buf].gitsigns_commit_base ~= nil or vim.bo[buf].buftype ~= '' then
    return
  end
  if review.files[vim.fs.normalize(vim.api.nvim_buf_get_name(buf))] then
    commit_base.set_range(buf, review.base, review.tip)
  end
end

local function clear_marks()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.b[buf].gitsigns_commit_base ~= nil then
      commit_base.reset(buf)
    end
  end
end

-- neo-tree can only diff a base against HEAD, so it follows ranges that end there.
local function neotree_base(base)
  if base then
    require('neo-tree.command').execute({ action = 'show', source = 'git_status', git_base = base })
  elseif package.loaded['neo-tree'] then
    local manager = require('neo-tree.sources.manager')
    manager.get_state('git_status').git_base_by_worktree = nil
    manager.refresh('git_status')
  end
end

local function counts(block)
  local added, removed = 0, 0
  for _, hunk in ipairs(block.hunks) do
    for i = 2, #hunk.diff do
      local c = hunk.diff[i]:sub(1, 1)
      if c == '+' then
        added = added + 1
      elseif c == '-' then
        removed = removed + 1
      end
    end
  end
  return added, removed
end

local function block_diff(block)
  local lines = vim.deepcopy(block.header)
  for _, hunk in ipairs(block.hunks) do
    vim.list_extend(lines, hunk.diff)
  end
  return table.concat(lines, '\n')
end

-- Files as a tree: directories first, then files, both sorted by name, with
-- single-child directory chains collapsed into one row (app/Http/Controllers).
local function tree_items()
  local top = { dirs = {}, files = {} }
  for _, block in ipairs(review.blocks) do
    local parts = vim.split(block.file, '/', { plain = true })
    local node = top
    for i = 1, #parts - 1 do
      node.dirs[parts[i]] = node.dirs[parts[i]] or { name = parts[i], path = table.concat(parts, '/', 1, i), dirs = {}, files = {} }
      node = node.dirs[parts[i]]
    end
    table.insert(node.files, block)
  end

  local items = {}
  local root_item = { root = true, text = '' }

  local function add(node, parent)
    local dirs = vim.tbl_values(node.dirs)
    for _, dir in ipairs(dirs) do
      while #dir.files == 0 and vim.tbl_count(dir.dirs) == 1 do
        local _, child = next(dir.dirs)
        dir.name, dir.path, dir.dirs, dir.files = dir.name .. '/' .. child.name, child.path, child.dirs, child.files
      end
    end
    table.sort(dirs, function(a, b)
      return a.name < b.name
    end)
    table.sort(node.files, function(a, b)
      return a.file < b.file
    end)

    local entries = vim.list_extend(vim.list_extend({}, dirs), node.files)
    for i, entry in ipairs(entries) do
      local last = i == #entries
      if entry.dirs then
        local item = { text = entry.path .. '/', dir = true, name = entry.name, parent = parent, last = last }
        items[#items + 1] = item
        local first = #items + 1
        add(entry, item)
        local diffs, added, removed = {}, 0, 0
        for j = first, #items do
          if not items[j].dir then
            diffs[#diffs + 1] = items[j].diff
            added, removed = added + items[j].added, removed + items[j].removed
          end
        end
        item.diff, item.added, item.removed = table.concat(diffs, '\n'), added, removed
      else
        local added, removed = counts(entry)
        local hunk = entry.hunks[1]
        items[#items + 1] = {
          text = entry.file,
          file = entry.file,
          cwd = review.root,
          name = vim.fs.basename(entry.file),
          status = entry.new and 'A' or entry.delete and 'D' or entry.rename and 'R' or 'M',
          rename = entry.rename and entry.rename.from or nil,
          diff = block_diff(entry),
          pos = { hunk and hunk.line or 1, 0 },
          added = added,
          removed = removed,
          parent = parent,
          last = last,
        }
      end
    end
  end

  add(top, root_item)
  return items
end

local status_hl = {
  A = 'SnacksPickerGitStatusAdded',
  M = 'SnacksPickerGitStatusModified',
  D = 'SnacksPickerGitStatusDeleted',
  R = 'SnacksPickerGitStatusRenamed',
}

local function format(item, picker)
  local ret = Snacks.picker.format.tree(item, picker)
  if item.dir then
    local icon, hl = Snacks.util.icon(item.name, 'directory')
    ret[#ret + 1] = { Snacks.picker.util.align(icon, 2), hl or 'SnacksPickerDirectory' }
    ret[#ret + 1] = { item.name, 'SnacksPickerDirectory' }
  else
    local icon, hl = Snacks.util.icon(item.name, 'file')
    ret[#ret + 1] = { Snacks.picker.util.align(icon, 2), hl }
    ret[#ret + 1] = { item.name, item.status == 'D' and 'SnacksPickerGitStatusDeleted' or 'GitSignsCommit' }
    ret[#ret + 1] = { ' ' }
    ret[#ret + 1] = { item.status, status_hl[item.status] }
  end
  if item.added > 0 then
    ret[#ret + 1] = { ' +' .. item.added, 'Added' }
  end
  if item.removed > 0 then
    ret[#ret + 1] = { ' -' .. item.removed, 'Removed' }
  end
  if item.rename then
    ret[#ret + 1] = { ' ← ' .. item.rename, 'SnacksPickerComment' }
  end
  return ret
end

function M.active()
  return review ~= nil
end

--- Open the tree picker for the review in progress.
function M.pick()
  if not review then
    vim.notify('No review in progress: <leader>gc, then <a-r> on the first commit', vim.log.levels.WARN)
    return
  end
  Snacks.picker.pick({
    source = 'git_review',
    title = 'Review ' .. range_label() .. ' (' .. #review.blocks .. ' files)',
    items = tree_items(),
    format = format,
    preview = 'diff',
    layout = 'ivy',
    matcher = { keep_parents = true },
    sort = { fields = { 'idx' } },
    confirm = function(picker, item)
      if not item then
        return
      elseif item.dir then
        picker:action('list_down')
      elseif item.status == 'D' then
        vim.notify(item.file .. ' was deleted in this range', vim.log.levels.INFO)
      else
        picker:action('jump')
      end
    end,
  })
end

--- Start reviewing the changes between `base` and `tip` (default: HEAD).
function M.start(base, tip)
  tip = tip or 'HEAD'
  local root = vim.trim(git(vim.uv.cwd(), { 'rev-parse', '--show-toplevel' }) or '')
  if root == '' then
    vim.notify('Not in a git repository', vim.log.levels.WARN)
    return
  end
  -- A range from the root commit has no parent to start from.
  local resolved = vim.trim(git(root, { 'rev-parse', '--verify', '--quiet', base }) or '')
  base = resolved ~= '' and resolved or EMPTY_TREE

  local out = git(root, { 'diff', '--no-color', '--no-ext-diff', '-M', base, tip })
  if not out then
    vim.notify('git diff ' .. base .. ' ' .. tip .. ' failed', vim.log.levels.ERROR)
    return
  end
  local blocks = require('snacks.picker.source.diff').parse(vim.split(out, '\n', { plain = true })).blocks
  if #blocks == 0 then
    vim.notify('No changes in this range', vim.log.levels.INFO)
    return
  end

  clear_marks()
  local files = {}
  for _, block in ipairs(blocks) do
    files[vim.fs.normalize(root .. '/' .. block.file)] = true
  end
  review = { base = base, tip = tip, root = root, blocks = blocks, files = files }

  vim.api.nvim_clear_autocmds({ group = augroup })
  vim.api.nvim_create_autocmd('BufEnter', {
    group = augroup,
    callback = function(ev)
      mark(ev.buf)
    end,
  })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      mark(buf)
    end
  end

  neotree_base(tip == 'HEAD' and base or nil)
  M.pick()
end

--- Start a review from commits picked in a snacks git_log picker: from the
--- oldest one through the newest one, or through HEAD when only one is picked.
function M.start_from_log(items)
  items = vim.tbl_filter(function(item)
    return item.commit ~= nil
  end, items)
  if #items == 0 then
    return
  end
  table.sort(items, function(a, b)
    return a.idx < b.idx
  end)
  M.start(items[#items].commit .. '^', #items > 1 and items[1].commit or 'HEAD')
end

--- End the review: drop the marks and neo-tree's base.
function M.stop()
  if not review then
    return
  end
  review = nil
  vim.api.nvim_clear_autocmds({ group = augroup })
  clear_marks()
  neotree_base(nil)
end

return M
