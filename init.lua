-- rex-files-sidecar: a yazi file sidebar on the right of a Rex tab. MIT License, see LICENSE.
--
--   dofile(os.getenv("HOME") .. "/.config/rex/plugins/rex-files-sidecar/init.lua").setup({ key = "ctrl+b>e" })
--
-- setup{ key, ratio }, both optional; see README.md. The sidebar is the pane labelled
-- "rex-files-sidecar": the action closes this tab's sidebar, or opens one if there is none.

local M = {}
local LABEL = "rex-files-sidecar"

-- If yazi is missing, say so and wait, instead of the pane closing before it can be read.
local LAUNCH = [[
command -v yazi >/dev/null 2>&1 || {
  echo "rex-files-sidecar: yazi not found. Install it: https://yazi-rs.github.io/docs/installation"
  printf "Press Enter to close."; read -r _; exit 1; }
exec yazi "$1"]]

-- The focused pane's working directory. Adapted from leaf's Rex plugin
-- (MIT, Copyright (c) 2026 Deepanshu Mishra; see LICENSE).
local function cwd(block_id)
  local info = rex.block.call("com.superlogical.terminal", "process", { block_id = block_id })
  local d = type(info) == "table" and type(info.foreground) == "table" and info.foreground.cwd
  if type(d) == "string" and d:sub(1, 1) == "/" then return d end
end

-- The tab's outermost split, so the sidebar runs the tab's full height.
local function root(session_id, window_id)
  local ok, view = pcall(function() return rex.session.view{ session_id = session_id } end)
  if not ok or type(view) ~= "table" then return nil end
  for _, w in ipairs(view.windows or {}) do
    if w.window_id == window_id then
      for _, layer in ipairs(w.layers or {}) do
        local node = layer.kind == "tiled" and layer.layout
        if type(node) == "table" then return node.split and node.split.split_id or node.block_id end
      end
    end
  end
end

function M.setup(opts)
  opts = type(opts) == "table" and opts or {}
  rex.action{
    name = "files_toggle",
    title = "Files: Toggle Sidebar",
    description = "Open or close a yazi file sidebar on the right of this tab.",
    category = "Files",
    run = function(ctx)
      local sid = ctx.session_id
      local listed = rex.session.list_blocks{ session_id = sid }
      local blocks = type(listed) == "table" and listed.blocks or {}
      local win
      for _, b in ipairs(blocks) do
        if b.block_id == ctx.block_id then win = b.window_id end
      end
      if not win then error("rex-files-sidecar: click into a pane in a tab first.", 0) end

      local closed = false
      for _, b in ipairs(blocks) do
        if b.label == LABEL and b.window_id == win then
          local _, err = rex.call("block.close", { session_id = sid, block_id = b.block_id })
          if err then error("rex-files-sidecar: " .. tostring(err), 0) end
          closed = true
        end
      end
      if closed then return end

      local dir = cwd(ctx.block_id) or os.getenv("HOME") or "/"
      local _, err = rex.session.new_split{
        session_id = sid,
        anchor_id = root(sid, win) or ctx.block_id,
        direction = "horizontal", side = "after", ratio = opts.ratio or 0.7, focus = true,
        layout = { block = { flavor = "com.superlogical.terminal.shell", label = LABEL,
          options = { cwd = dir, command = { "/bin/sh", "-c", LAUNCH, "rex-files-sidecar", dir } } } },
      }
      if err then error("rex-files-sidecar: " .. tostring(err), 0) end
    end,
  }
  -- An empty key is a config error Rex reports even inside pcall, so skip it.
  if type(opts.key) == "string" and opts.key ~= "" then rex.bind(opts.key, "files_toggle") end
end

return M
