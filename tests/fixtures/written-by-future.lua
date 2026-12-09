a=1

-- >>> rex-files-sidecar >>>
-- rex-files-sidecar block format: 99
-- (a block as a much newer version might write it)
do
  local ok, err = pcall(function()
    dofile("@PLUGIN@").setup_v99(rex_files_sidecar)
  end)
end
-- <<< rex-files-sidecar <<<
