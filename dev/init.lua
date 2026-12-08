-- [DEV] Config for the development Rex server only (scripts/dev.sh up).
-- Your real Rex config (~/.config/rex/init.lua) never reads this file.
--
-- It loads plugin/init.lua straight from this checkout, so edits show up after
-- `scripts/dev.sh reload`, and wraps it in pcall the same way install.sh does.

local here = debug.getinfo(1, "S").source:gsub("^@", "")
local root = here:match("^(.*)/dev/init%.lua$") or "."

local ok, err = pcall(function()
  local plugin = dofile(root .. "/plugin/init.lua")
  plugin.setup({ env = "dev", key = "ctrl+b>e" })
  -- Test-only: a second sidebar whose yazi does not exist (tests/smoke.sh, check 8).
  plugin.setup({
    env = "dev",
    name = "files_toggle_noyazi",
    label = "rex-files-dev-noyazi",
    yazi = "rex-files-sidecar-no-such-yazi",
  })
end)
if not ok then rex.log("warn", "rex-files-sidecar: " .. tostring(err)) end
