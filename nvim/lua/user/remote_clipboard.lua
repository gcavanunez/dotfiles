-- Clipboard for sessions whose yanks may need to reach another machine:
-- every copy is emitted as OSC 52 (inside tmux this becomes a tmux buffer,
-- rebroadcast to every attached client, local or SSH). Copies also go to the
-- local clipboard (Wayland, or the macOS pasteboard inside Rex), and paste
-- prefers it, so content copied in other apps remains pasteable; without
-- one, paste is an OSC 52 query that tmux (or the terminal) answers.
local M = {}

local function proc_lines(pid, file)
  local ok, lines = pcall(vim.fn.readfile, "/proc/" .. pid .. "/" .. file)
  return ok and lines or {}
end

local function proc_ppid(pid)
  for _, line in ipairs(proc_lines(pid, "status")) do
    local ppid = line:match("^PPid:%s+(%d+)")
    if ppid then
      return tonumber(ppid)
    end
  end
end

local function ancestor_process_named(name)
  local pid = vim.fn.getpid()

  for _ = 1, 16 do
    local ppid = proc_ppid(pid)
    if not ppid or ppid <= 1 then
      return false
    end

    local comm = proc_lines(ppid, "comm")[1] or ""
    if comm:find(name, 1, true) then
      return true
    end

    pid = ppid
  end

  return false
end

function M.setup()
  local in_tmux = vim.env.TMUX ~= nil
  local in_ssh = vim.env.SSH_TTY ~= nil or vim.env.SSH_CONNECTION ~= nil
  local in_herdr = vim.env.HERDR_PANE_ID ~= nil or ancestor_process_named("herdr")
  -- A Rex pane may be shown by a Rex app on another device, such as a Linux
  -- server viewed from a Mac, or this Mac viewed from another Mac, so copies
  -- must travel through the terminal as well as this machine's clipboard.
  local in_rex = vim.env.REX_BLOCK ~= nil

  if not (in_tmux or in_ssh or in_herdr or in_rex) then
    return
  end

  local osc52 = require("vim.ui.clipboard.osc52")
  local has_wayland = vim.env.WAYLAND_DISPLAY ~= nil
    and vim.fn.executable("wl-copy") == 1
    and vim.fn.executable("wl-paste") == 1
  local has_pasteboard = in_rex
    and vim.fn.has("mac") == 1
    and vim.fn.executable("pbcopy") == 1
    and vim.fn.executable("pbpaste") == 1

  local function local_copy_cmd(register)
    if has_wayland then
      local cmd = { "wl-copy", "--sensitive", "--type", "text/plain" }
      if register == "*" then
        cmd[#cmd + 1] = "--primary"
      end
      return cmd
    elseif has_pasteboard then
      return { "pbcopy" }
    end
  end

  local function local_paste_cmd(register)
    if has_wayland then
      local cmd = { "wl-paste", "--no-newline" }
      if register == "*" then
        cmd[#cmd + 1] = "--primary"
      end
      return cmd
    elseif has_pasteboard then
      return { "pbpaste" }
    end
  end

  local last_copy = {}

  -- Whether text read back from the local clipboard is our own last yank,
  -- ignoring the final newline that line-wise copies gain on the way out.
  local function is_last_copy(last, lines)
    if #lines == #last + 1 and lines[#lines] == "" then
      lines = vim.list_slice(lines, 1, #last)
    end
    return vim.deep_equal(last, lines)
  end

  local function copy(register)
    local emit = osc52.copy(register)

    return function(lines, regtype)
      last_copy[register] = { lines, regtype }
      local cmd = local_copy_cmd(register)
      if cmd then
        vim.fn.system(cmd, lines)
      end

      if vim.g.omarchy_remote_clipboard_osc52 ~= false then
        emit(lines)
      end
    end
  end

  local function paste(register)
    local cmd = local_paste_cmd(register)
    if not cmd then
      -- Rex left OSC 52 clipboard queries unanswered when tested, which would
      -- stall each paste, so paste the last yank instead.
      if in_rex and not in_tmux then
        return function()
          return last_copy[register] or {}
        end
      end
      return osc52.paste(register)
    end

    return function()
      local lines = vim.fn.systemlist(cmd, "", 1)
      if vim.v.shell_error ~= 0 then
        return {}
      end
      -- Keep the register type of our own yank, as Neovim's built-in
      -- provider does, so a line-wise yank still pastes as whole lines.
      local last = last_copy[register]
      if last and is_last_copy(last[1], lines) then
        return last
      end
      return lines
    end
  end

  vim.g.clipboard = {
    name = "OmarchyRemoteClipboard",
    copy = { ["+"] = copy("+"), ["*"] = copy("*") },
    paste = { ["+"] = paste("+"), ["*"] = paste("*") },
    cache_enabled = 0,
  }
end

return M
