a=1
rex_files_sidecar = { key = "ctrl+b>g" }

-- >>> rex-files-sidecar >>>
-- Managed by rex-files-sidecar (scripts/install.sh); scripts/uninstall.sh removes it.
-- Settings go in a rex_files_sidecar = { ... } line above this block, not in it.
-- A broken plugin only logs a warning here; the rest of this file still loads.
do
  local ok, err = pcall(function()
    dofile("@PLUGIN@").setup(rex_files_sidecar or { key = "ctrl+b>e" })
  end)
  if not ok then rex.log("warn", "rex-files-sidecar: " .. tostring(err)) end
end
-- <<< rex-files-sidecar <<<
