-- rex-files-sidecar: open and close a yazi file sidebar on the right of a Rex tab.
-- MIT License. See LICENSE.
--
-- scripts/install.sh loads this from your Rex config (~/.config/rex/init.lua):
--
--   do
--     local ok, err = pcall(function()
--       dofile("/path/to/plugins/rex-files-sidecar/init.lua").setup(rex_files_sidecar or { key = "ctrl+b>e" })
--     end)
--     if not ok then rex.log("warn", "rex-files-sidecar: " .. tostring(err)) end
--   end
--
-- setup(opts), every field optional:
--   key    key to bind, such as "ctrl+b>e". Left out, nothing is bound (use the palette).
--   name   action name. Default "files_toggle".
--   label  pane label that marks a sidebar. Default "rex-files-sidecar" ("rex-files-sidecar-dev"
--          with env = "dev"). Only panes with this exact label in the same tab are ever closed.
--   ratio  share of the width the tab's existing panes keep. Default 0.7, so the sidebar gets 30%.
--   yazi   the yazi program, a name looked up on PATH or an absolute path. Default "yazi".
--   path   directories to put in front of PATH for the sidebar. Default: none, so yazi and
--          everything it runs are found on your own shell's PATH.
--   env    "dev" adds " [DEV]" to the action's title and uses the "rex-files-sidecar-dev" label,
--          so a development copy is easy to tell apart.
--
-- The action only does three things: find this tab's sidebar by its label, close it if
-- there is one, open one if there isn't. It keeps no state of its own, so it stays right
-- after Rex reloads the config.

local M = {}

local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"

-- Runs yazi, or explains how to get it and waits, so the pane doesn't vanish unread.
local LAUNCH = [[
if ! command -v "$1" >/dev/null 2>&1; then
  printf 'rex-files-sidecar: yazi was not found (looked for "%s" on PATH).\n' "$1"
  printf 'Install it from https://yazi-rs.github.io/docs/installation\n'
  printf 'then open the sidebar again. Press Enter to close this pane.'
  read -r _
  exit 1
fi
exec "$1" "$2"
]]

-- The directory the pane's foreground program works in, as the operating system reports it.
-- (Adapted from cwd() in leaf's Rex plugin, MIT, Copyright (c) 2026 Deepanshu Mishra; see LICENSE.
-- leaf also falls back to the path the shell last reported through the terminal. That path can
-- be set by anything printed in the pane, so this plugin uses the home directory instead.)
local function cwd(block_id)
  local info = rex.block.call(TERMINAL, "process", { block_id = block_id })
  if type(info) == "table" and type(info.foreground) == "table"
    and type(info.foreground.cwd) == "string" and info.foreground.cwd:sub(1, 1) == "/" then
    return info.foreground.cwd
  end
  return nil
end

function M.setup(opts)
  opts = opts or {}
  local dev = opts.env == "dev"
  local label = opts.label or (dev and "rex-files-sidecar-dev" or "rex-files-sidecar")
  local tag = dev and " [DEV]" or ""
  local name = opts.name or "files_toggle"
  local ratio = opts.ratio or 0.7
  local yazi = opts.yazi or "yazi"
  local home = os.getenv("HOME") or ""
  local path = opts.path

  local function blocks(session_id)
    local listed = rex.session.list_blocks{ session_id = session_id }
    if type(listed) ~= "table" or type(listed.blocks) ~= "table" then return {} end
    return listed.blocks
  end

  -- The tab's outermost split (or its only pane), so the sidebar runs the full height of
  -- the tab instead of splitting just one pane.
  local function window_root(session_id, window_id)
    local view = rex.session.view{ session_id = session_id }
    if type(view) ~= "table" or type(view.windows) ~= "table" then return nil end
    for _, win in ipairs(view.windows) do
      if win.window_id == window_id and type(win.layers) == "table" then
        for _, layer in ipairs(win.layers) do
          if layer.kind == "tiled" and type(layer.layout) == "table" then
            local node = layer.layout
            if type(node.split) == "table" then return node.split.split_id end
            return node.block_id
          end
        end
      end
    end
    return nil
  end

  rex.action{
    name = name,
    title = "Files: Toggle Sidebar" .. tag,
    description = "Open or close a yazi file sidebar on the right of this tab, in this pane's directory.",
    category = "Files",
    keywords = "files sidebar tree yazi explorer finder browse directory folder",
    run = function(ctx)
      if ctx.block_id == nil then
        error("rex-files-sidecar: no pane has focus; click into a pane and try again.", 0)
      end

      local all = blocks(ctx.session_id)
      local window_id
      for _, b in ipairs(all) do
        if b.block_id == ctx.block_id then window_id = b.window_id end
      end
      if window_id == nil then
        error("rex-files-sidecar: this pane isn't in a tab (it may be floating or detached).", 0)
      end

      -- Close this tab's sidebar if there is one (all of them, if a race ever opened two).
      local closed = false
      for _, b in ipairs(all) do
        if b.label == label and b.window_id == window_id then
          -- Lua has no rex.block.close; call the block.close API method directly.
          local _, err = rex.call("block.close", { session_id = ctx.session_id, block_id = b.block_id })
          if err ~= nil then error("rex-files-sidecar: couldn't close the sidebar: " .. tostring(err), 0) end
          closed = true
        end
      end
      if closed then return end

      -- Otherwise open one.
      local dir = cwd(ctx.block_id)
      local options = {
        command = { "/bin/sh", "-c", LAUNCH, "rex-files-sidecar", yazi, dir or (home ~= "" and home or "/") },
      }
      if path ~= nil then options.path_prepend = path end
      if dir ~= nil then options.cwd = dir end
      local _, err = rex.session.new_split{
        session_id = ctx.session_id,
        anchor_id = window_root(ctx.session_id, window_id) or ctx.block_id,
        direction = "horizontal",
        side = "after",
        ratio = ratio,
        focus = true,
        layout = { block = { flavor = SHELL, label = label, options = options } },
      }
      if err ~= nil then error("rex-files-sidecar: couldn't open the sidebar: " .. tostring(err), 0) end
    end,
  }

  if opts.key ~= nil and opts.key ~= "" then rex.bind(opts.key, name) end
end

return M
