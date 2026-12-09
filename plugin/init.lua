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
-- setup(opts), every field optional (unknown or invalid fields are ignored with a warning; see
-- SETTINGS below and "Compatibility" in README.md):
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
-- there is one, open one if there isn't. The label is its only state, so it stays right after
-- Rex reloads the config or restarts.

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
-- (Adapted from cwd() in leaf's Rex plugin, MIT, Copyright (c) 2026 Deepanshu Mishra; see THIRD_PARTY_NOTICES.md.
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

-- Settings this version understands, and the type each must have. Compatibility rules:
--   * a setting this version doesn't know (say, from a newer version) is ignored with a warning;
--   * a setting of the wrong type is ignored with a warning, and its default is used;
--   * if a setting is ever renamed, the old name keeps working (add it to RENAMED below).
-- None of this can stop the plugin from loading. Values are checked against the rules Rex 1.0.1
-- applies or that keep the sidebar findable (name: [a-z0-9_]+, other characters become _; label: must
-- start with rex-files-sidecar, then A-Z a-z 0-9 - _ ., up to 64; path: a non-empty list). Rex itself checks the key (one it doesn't understand is a config error `rex config check`
-- reports), and a newer Rex may add rules: then pressing the key shows Rex's error.
local SETTINGS = {
  key = "string", ratio = "number", yazi = "string", path = "table",
  label = "string", name = "string", env = "string",
}
local RENAMED = {} -- old name = new name

local function warn(msg) rex.log("warn", "rex-files-sidecar: " .. msg) end

local function clean_settings(opts)
  if opts == nil then return {} end
  if type(opts) ~= "table" then
    warn("rex_files_sidecar should be a table like { key = \"ctrl+b>e\" }, not a " .. type(opts) .. "; using no settings")
    return {}
  end
  local out = {}
  for k, v in pairs(opts) do
    local name = RENAMED[k] or k
    local want = SETTINGS[name]
    if want == nil then
      local shown = type(k) == "string" and k or ("(a " .. type(k) .. " key)")
      warn("ignoring unknown setting " .. shown .. " (it may be for a newer version)")
    elseif type(v) ~= want then
      warn("ignoring setting " .. name .. ": it should be a " .. want .. ", not a " .. type(v))
    elseif name == "name" and not v:match("^[a-z0-9_]+$") then
      -- Made valid rather than dropped: falling back to files_toggle would take over another
      -- setup's action and key.
      local fixed = v:lower():gsub("[^a-z0-9_]", "_")
      if fixed == "" or fixed == "files_toggle" then fixed = "files_toggle_custom" end
      warn("setting name " .. string.format("%q", v) .. " isn't a valid Rex action name (a-z 0-9 _); using " .. fixed)
      out.name = fixed
    elseif name == "label" and not (#v <= 64 and v:match("^rex%-files%-sidecar[A-Za-z0-9_.-]*$")) then
      -- The key closes every pane in the tab with this label, so it must never match a pane that
      -- isn't a sidebar (Rex labels every plain pane "shell"). It stays in rex-files-sidecar's own
      -- namespace, in characters Rex keeps exactly as given.
      warn("ignoring setting label: it must start with rex-files-sidecar and use only letters, digits, - _ . (up to 64)")
    elseif name == "yazi" and (v == "" or v:find("\0", 1, true)) then
      warn("ignoring setting yazi: it should be a program name or path")
    elseif name == "ratio" and not (v > 0 and v < 1) then
      warn("ignoring setting ratio: it should be between 0 and 1")
    elseif name == "path" then
      -- Rex wants a JSON array: a non-empty 1..n list of folder names.
      local n, ok = 0, true
      for _ in pairs(v) do n = n + 1 end
      for i, d in pairs(v) do
        if type(i) ~= "number" or i < 1 or i > n or i % 1 ~= 0 then ok = false
        elseif type(d) ~= "string" or d == "" or d:find("\0", 1, true) then ok = false end
      end
      if n == 0 then ok = false end
      if ok then out.path = v else warn("ignoring setting path: it should be a list of folder names") end
    else
      out[name] = v
    end
  end
  return out
end

function M.setup(opts)
  opts = clean_settings(opts)
  local dev = opts.env == "dev"
  local tag = dev and " [DEV]" or ""
  local name = opts.name or "files_toggle"
  -- Each setup gets its own label, so two sidebars never close each other.
  -- "." can't appear in a name, so rex-files-sidecar.<name> never equals rex-files-sidecar-dev.
  local label = opts.label or ((dev and "rex-files-sidecar-dev" or "rex-files-sidecar")
    .. (name ~= "files_toggle" and ("." .. name) or ""))

  local ratio = opts.ratio or 0.7
  local yazi = opts.yazi or "yazi"

  local home = os.getenv("HOME") or ""
  local path = opts.path

  -- Rex compatibility: rex.call closes panes (there is no rex.block.close in Rex 1.0.1). If a
  -- Rex version lacks it, opening still works and closing explains what to do instead.
  local can_close = type(rex.call) == "function"
  if not can_close then warn("this Rex has no rex.call, so the sidebar can't be closed with the key; close it like any pane") end

  local function blocks(session_id)
    local listed = rex.session.list_blocks{ session_id = session_id }
    if type(listed) ~= "table" or type(listed.blocks) ~= "table" then return {} end
    return listed.blocks
  end

  -- The tab's outermost split (or its only pane), so the sidebar runs the full height of
  -- the tab instead of splitting just one pane.
  -- If session.view is missing or fails (another Rex version), nil: the caller splits the pane.
  local function window_root(session_id, window_id)
    local ok, view = pcall(function() return rex.session.view{ session_id = session_id } end)
    if not ok or type(view) ~= "table" or type(view.windows) ~= "table" then return nil end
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
        -- The label alone decides. It is always in rex-files-sidecar's own namespace (see
        -- clean_settings), so it never matches Rex's own labels, and it still matches a sidebar
        -- that Rex restored after a restart (as a plain shell, without yazi).
        if b.label == label and b.window_id == window_id then
          if not can_close then
            error("rex-files-sidecar: this Rex can't close panes from a plugin; close the sidebar like any other pane.", 0)
          end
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
