#!/bin/bash
# Remove rex-files-sidecar from your Rex config.
#
#   scripts/uninstall.sh [--config PATH] [--no-reload] [--dry-run]
#
# Checks first, writes last: backs the config up to ~/.local/state/rex-files-sidecar/backups/,
# deletes the plugin file install.sh copied to <config dir>/plugins/rex-files-sidecar/init.lua
# (and those folders if they are then empty; other files are kept), removes the block between
# "-- >>> rex-files-sidecar >>>" and "-- <<< rex-files-sidecar <<<" (and the blank line before
# it; a config left empty is deleted, or emptied if it is a symlink), and reloads Rex if it is
# running. Lines outside the block, such as a rex_files_sidecar = { ... } line, are kept.
#
# Exit status: 0 done (or nothing to do); 1 failed, nothing changed; 2 bad usage;
#              3 removed, but `rex config reload` failed (run it yourself);
#              4 a write failed partway (the message names the backup to restore).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

usage() { sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

cfg=""; explicit=0; no_reload=0; dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --config) [ $# -ge 2 ] && [ -n "$2" ] || { say "--config needs a path"; usage; }; cfg=$2; explicit=1; shift 2 ;;
    --no-reload) no_reload=1; shift ;;
    --dry-run) dry=1; shift ;;
    -h|--help) usage ;;
    *) say "unknown option: $1"; usage ;;
  esac
done

not_root
need_rex
cfg=${cfg:-$(default_config)}
lua_safe "$cfg"                      # before abspath: it would silently drop trailing newlines
cfg=$(abspath "$cfg")
plugin_dir=$(plugin_dir_for "$cfg")
plugin_file="$plugin_dir/init.lua"
check_config "$cfg"

has_plugin=0; { [ -e "$plugin_file" ] || [ -L "$plugin_file" ]; } && has_plugin=1
if ! has_block "$cfg" && [ "$has_plugin" = 0 ]; then
  say "nothing to do: rex-files-sidecar is not installed in $cfg"
  exit 0
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/rex-files-sidecar.XXXXXX") || die "can't make a temp folder; nothing was changed"   # mode 700
trap 'rm -rf "$work"' EXIT
strip_block "$cfg" >"$work/new.lua"

if [ "$dry" = 1 ]; then
  say "dry run: nothing will change. A real run would:"
  if has_block "$cfg"; then
    say "  check     your config without the block, with rex config check in a private temp folder"
    say "  back up   $cfg -> $BACKUP_DIR/ (created if needed)"
  fi
  [ "$has_plugin" = 1 ] && say "  delete    $plugin_file, then $plugin_dir and $(dirname "$plugin_dir") if they are empty"
  if has_block "$cfg"; then
    if [ -s "$work/new.lua" ] || [ -L "$cfg" ]; then say "  change    $cfg as below"; else say "  delete    $cfg (nothing else is left in it)"; fi
  fi
  say_plan_reload "$cfg" "$explicit" "$no_reload"
  if has_block "$cfg"; then diff -u "$cfg" "$work/new.lua" >&2 || true; fi
  exit 0
fi

# Check everything before writing anything.
if has_block "$cfg"; then
  if [ -s "$work/new.lua" ]; then
    config_check "$work/new.lua" >/dev/null || die "your config without the block doesn't pass 'rex config check'; nothing was changed"
  fi
  check_targets "$cfg" "$plugin_file"
  writable "$cfg" || die "can't write $cfg; nothing was changed"
  writable "$(dirname "$cfg")" || die "can't write in $(dirname "$cfg"); nothing was changed"
  backup_possible
fi
if [ "$has_plugin" = 1 ] && ! writable "$plugin_dir"; then
  die "can't delete $plugin_file (its folder is read-only); nothing was changed"
fi

# Write: backup, plugin, config.
bak="(none)"
if has_block "$cfg"; then bak=$(backup "$cfg"); say "backup:    $bak"; fi
rm -f "$plugin_file" || die "couldn't delete $plugin_file; your config was not changed"
rmdir "$plugin_dir" 2>/dev/null || [ ! -d "$plugin_dir" ] || say "kept:      $plugin_dir (it has other files)"
rmdir "$(dirname "$plugin_dir")" 2>/dev/null || true
if has_block "$cfg"; then
  if [ -s "$work/new.lua" ] || [ -L "$cfg" ]; then
    cat "$work/new.lua" >"$cfg" || write_failed "$cfg" "$bak"   # write-through: keeps permissions and symlinks
  else
    rm -f "$cfg" || write_failed "$cfg" "$bak"
  fi
fi
say "removed:   rex-files-sidecar from $cfg"
reload_if_live "$cfg" "$explicit" "$no_reload"
