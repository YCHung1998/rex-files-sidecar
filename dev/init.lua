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
    name = "files_toggle_noyazi",   -- its sidebars get the label rex-files-sidecar-dev.files_toggle_noyazi
    yazi = "rex-files-sidecar-no-such-yazi",
  })
  -- Test-only: settings Rex 1.0.1 would reject or rewrite (tests/smoke.sh, check 9). The plugin must
  -- fall back, so this opens a sidebar labelled rex-files-sidecar-dev.files_toggle_badsettings.
  plugin.setup({
    env = "dev",
    name = "files_toggle_badsettings",
    label = "my sidebar ",   -- Rex would trim it to "my sidebar", and then never find it to close
    path = {},
  })
  -- Test-only: label = "shell", the label Rex gives every plain pane (tests/smoke.sh, check 10).
  -- It must be refused, or the key would close every pane in the tab.
  plugin.setup({ env = "dev", name = "files_toggle_shelllabel", label = "shell" })
  -- Test-only: yazi through a wrapper that doesn't exec (tests/smoke.sh, check 12).
  plugin.setup({ env = "dev", name = "files_toggle_wrapper", yazi = root .. "/tests/fixtures/yazi-wrapper.sh" })
end)
if not ok then rex.log("warn", "rex-files-sidecar: " .. tostring(err)) end
