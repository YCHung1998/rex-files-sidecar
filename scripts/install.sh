#!/bin/bash
# Install (or update) rex-files-sidecar into your Rex config.
#
#   scripts/install.sh [--config PATH] [--no-reload] [--dry-run] [--replace-block]
#
#   --config PATH     the Rex config to change (default: $REX_CONFIG, else ~/.config/rex/init.lua)
#   --no-reload       don't run `rex config reload` afterwards
#   --dry-run         print everything a real run would do, and change nothing
#   --replace-block   overwrite the block even if it was edited by hand
#
# Settings, including the key: put `rex_files_sidecar = { key = "ctrl+b>e", ratio = 0.7 }` on its
# own line above the block (`rex_files_sidecar = {}` binds no key). The block is always the same
# text and uses that table when it exists; install.sh never touches lines outside the block.
#
# It checks first and writes last. In a private temp folder it runs `rex config check` on your
# config as it is and on your config with the block (loading the plugin without pcall, so errors
# show); the second must load and register exactly one more action. Only then does it:
#   1. back the config up to ~/.local/state/rex-files-sidecar/backups/ ($XDG_STATE_HOME),
#   2. copy plugin/init.lua to <config dir>/plugins/rex-files-sidecar/init.lua,
#   3. write the block between "-- >>> rex-files-sidecar >>>" and "-- <<< rex-files-sidecar <<<"
#      (in place if it is already there, else at the end). Nothing else in the file changes.
#   4. reload Rex if it is running (it never starts it).
#
# Exit status: 0 done; 1 failed, your config and the plugin were not changed; 2 bad usage;
#              3 installed, but `rex config reload` failed (run it yourself);
#              4 a write failed partway (the message names the backup to restore).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

DEFAULT_KEY="ctrl+b>e"
# Compatibility (see "Compatibility" in README.md):
BLOCK_FORMAT=2      # format of the block this version writes; 1 = the unnumbered block of 0.3.x
TESTED_REX_API=31   # the Rex API revision this version was tested with (Rex 1.0.1)
cfg=""; explicit=0; no_reload=0; dry=0; replace=0
while [ $# -gt 0 ]; do
  case "$1" in
    --config) [ $# -ge 2 ] && [ -n "$2" ] || { say "--config needs a path"; usage; }; cfg=$2; explicit=1; shift 2 ;;
    --key|--no-key) say "$1 was removed in 0.3: choose the key in a rex_files_sidecar = { key = \"...\" } line (see --help)"; exit 2 ;;
    --no-reload) no_reload=1; shift ;;
    --dry-run) dry=1; shift ;;
    --replace-block) replace=1; shift ;;
    -h|--help) usage ;;
    *) say "unknown option: $1"; usage ;;
  esac
done

not_root
need_rex
# `|| true`: under pipefail, a `rex version` that fails must give a note, not end the script.
rex_api=$( { rex version 2>/dev/null || true; } | sed -n 's/^api: revision \([0-9][0-9]*\).*/\1/p' | head -1)
if [ -z "$rex_api" ]; then
  say "note: couldn't read the Rex API revision from 'rex version'; tested with revision $TESTED_REX_API (Rex 1.0.1)."
elif num_gt "$TESTED_REX_API" "$rex_api"; then
  say "note: your rex command reports API revision $rex_api, older than the tested revision $TESTED_REX_API (Rex 1.0.1). It may not work; updating Rex is safest."
elif num_gt "$rex_api" "$TESTED_REX_API"; then
  say "note: your rex command reports API revision $rex_api, newer than the tested revision $TESTED_REX_API (Rex 1.0.1). If the sidebar misbehaves, please open an issue."
fi
cfg=${cfg:-$(default_config)}
lua_safe "$cfg"                      # before abspath: it would silently drop trailing newlines
cfg=$(abspath "$cfg")
plugin_src="$ROOT/plugin/init.lua"
[ -f "$plugin_src" ] || die "plugin not found: $plugin_src"
plugin_dir=$(plugin_dir_for "$cfg")
plugin_dst="$plugin_dir/init.lua"
lua_safe "$cfg"
lua_safe "$plugin_src"
check_config "$cfg"
check_targets "$cfg" "$plugin_dst"
args="{ key = \"$DEFAULT_KEY\" }"

render_block() { # render_block <plugin path>
  cat <<EOF
$START_MARK
-- rex-files-sidecar block format: $BLOCK_FORMAT
-- Managed by rex-files-sidecar (scripts/install.sh); scripts/uninstall.sh removes it.
-- Settings go in a rex_files_sidecar = { ... } line above this block, not in it.
-- If the plugin fails to load, the rest of this file still loads.
do
  local ok, err = pcall(function()
    dofile("$1").setup(rex_files_sidecar or $args)
  end)
  if not ok then rex.log("warn", "rex-files-sidecar: " .. tostring(err)) end
end
$END_MARK
EOF
}

work=$(mktemp -d "${TMPDIR:-/tmp}/rex-files-sidecar.XXXXXX") || die "can't make a temp folder; nothing was changed"   # mode 700
tmp_plugin=""
trap 'rm -rf "$work"; [ -z "$tmp_plugin" ] || rm -f "$tmp_plugin"' EXIT

render_block "$plugin_dst" >"$work/block.lua"
printf '%s\ndofile("%s").setup(rex_files_sidecar or %s)\n%s\n' \
  "$START_MARK" "$plugin_src" "$args" "$END_MARK" >"$work/block-check.lua"   # no pcall: errors show
strip_block "$cfg" >"$work/base.lua"
with_block "$cfg" "$work/block.lua" >"$work/new.lua" || die "couldn't prepare the new config; nothing was changed"
with_block "$cfg" "$work/block-check.lua" >"$work/check.lua" || die "couldn't prepare the check; nothing was changed"

# The block in the config is one of: what this version writes; exactly what an older released
# version wrote (upgraded without asking: the user never edited it); written by a newer version
# (left alone: that version knows it better); or edited by hand (left alone unless asked).
# The script never reads settings out of a block: that would mean echoing arbitrary Lua back.
upgraded_from=""
if has_block "$cfg" && ! current_block "$cfg" | cmp -s - "$work/block.lua"; then
  if current_block "$cfg" | cmp -s - <(render_block_0_3 "$plugin_dst"); then
    upgraded_from="0.3"
  elif format_newer "$(block_format "$cfg")" && [ "$replace" = 0 ]; then
    say "rex-files-sidecar: the block in $cfg was written by a newer version of rex-files-sidecar"
    say "(block format $(block_format "$cfg"); this version writes format $BLOCK_FORMAT). Nothing was changed."
    say "Use that newer version's install.sh, or --replace-block to go back to this version."
    exit 1
  elif [ "$replace" = 0 ]; then
    say "rex-files-sidecar: the block in $cfg was edited by hand, so it was left alone. Nothing was changed."
    say "See the difference with --dry-run --replace-block. Move any settings you want to keep into a"
    say "rex_files_sidecar = { ... } line above the block yourself, then run again with --replace-block."
    exit 1
  fi
fi

if [ "$dry" = 1 ]; then
  say "dry run: nothing will change. A real run would:"
  [ -z "$upgraded_from" ] || say "  upgrade   the block written by rex-files-sidecar $upgraded_from (you never edited it)"
  say "  check     with rex config check, in a private temp folder: your config as it is, and"
  say "            your config with the block (this runs your config's Lua, as Rex does)"
  if [ -f "$cfg" ]; then say "  back up   $cfg -> $BACKUP_DIR/ (created if needed)"; else say "  create    $cfg"; fi
  say "  copy      $plugin_src -> $plugin_dst (folders created if needed)"
  say "  change    $cfg as below"
  say_plan_reload "$cfg" "$explicit" "$no_reload"
  if [ -f "$cfg" ]; then diff -u "$cfg" "$work/new.lua" >&2 || true; else cat "$work/new.lua" >&2; fi
  has_settings "$cfg" || prefix_note "$DEFAULT_KEY" "$cfg" "$work/base.lua"
  exit 0
fi

# Check everything before writing anything.
before=0
if [ -s "$work/base.lua" ]; then
  base=$(config_check "$work/base.lua") || die "your config doesn't pass 'rex config check' as it is; fix that first. Nothing was changed"
  before=$(count_of actions <<<"$base")
fi
after=$(config_check "$work/check.lua") || die "the plugin, or your config with it, failed 'rex config check'; nothing was changed"
[ "$(count_of actions <<<"$after")" = "$((before + 1))" ] \
  || die "your config with the block loads, but the plugin's action didn't register; nothing was changed"
writable "$cfg" || die "can't write $cfg; nothing was changed"
writable "$plugin_dir" || die "can't write in $plugin_dir; nothing was changed"
[ -f "$cfg" ] && backup_possible

# Write: backup, plugin, config.
bak="(none: $cfg did not exist)"
if [ -f "$cfg" ]; then bak=$(backup "$cfg"); say "backup:    $bak"; fi
mkdir -p "$plugin_dir" || die "couldn't create $plugin_dir; your config was not changed"
tmp_plugin=$(mktemp "$plugin_dir/.init.lua.XXXXXX") || die "couldn't write in $plugin_dir; your config was not changed"
if ! { cat "$plugin_src" >"$tmp_plugin" && chmod 644 "$tmp_plugin" && mv -f "$tmp_plugin" "$plugin_dst"; }; then
  die "couldn't copy the plugin to $plugin_dst; your config was not changed"
fi
tmp_plugin=""
cat "$work/new.lua" >"$cfg" || write_failed "$cfg" "$bak"   # write-through: keeps permissions and symlinks

[ -z "$upgraded_from" ] || say "upgraded:  the block written by rex-files-sidecar $upgraded_from"
say "installed: $plugin_dst"
say "config:    $cfg"
if has_settings "$cfg"; then
  say "key:       as set in your rex_files_sidecar = { ... } line, if it sets one"
else
  say "key:       $DEFAULT_KEY (choose another in a rex_files_sidecar = { key = \"...\" } line)"
  prefix_note "$DEFAULT_KEY" "$cfg" "$work/base.lua"
fi
reload_if_live "$cfg" "$explicit" "$no_reload"
