#!/bin/bash
# Tests for scripts/install.sh and scripts/uninstall.sh.
#
#   tests/install.test.sh        # exit 0 when every check passes
#
# Everything happens in a temp directory: a throwaway config, a throwaway backup directory
# (XDG_STATE_HOME), and fake `rex` / `id` commands where a failure has to be simulated.
# The real `rex config reload` is never run: every install either passes --no-reload or
# goes through a fake rex. The last check proves the real Rex config was not touched.
set -u

unset CDPATH
ROOT=$(cd "$(dirname "$0")/.." && pwd)
INSTALL="$ROOT/scripts/install.sh"
UNINSTALL="$ROOT/scripts/uninstall.sh"
REAL_CONFIG="${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"
REAL_REX=$(command -v rex)

pass=0
fail=0
ok()  { pass=$((pass + 1)); printf '  \033[32mPASS\033[0m %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf '  \033[31mFAIL\033[0m %s\n' "$*"; }
check() { local d=$1; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

real_sum() { [ -f "$REAL_CONFIG" ] && shasum -a 256 "$REAL_CONFIG" | cut -d' ' -f1 || echo missing; }
real_before=$(real_sum)

# A failed mktemp must stop here: with an empty name, cd "" stays put and the cleanup trap would delete the current folder.
TMP=$(mktemp -d "${TMPDIR:-/tmp}/rex-files-install.XXXXXX") || { echo "can't make a temp folder"; exit 2; }
TMP=$(cd "$TMP" && pwd -P) || exit 2
trap 'rm -rf "$TMP"' EXIT
export XDG_STATE_HOME="$TMP/state"
BACKUPS="$XDG_STATE_HOME/rex-files-sidecar/backups"
CFG="$TMP/rex/init.lua"
PLUGIN="$TMP/rex/plugins/rex-files-sidecar/init.lua"
mkdir -p "$TMP/rex"
cat >"$CFG" <<'EOF'
-- someone's existing config
rex.bind("ctrl+b>c", "client.tab.new")

-- >>> leaf >>>
-- a block managed by another tool; must survive byte for byte
-- <<< leaf <<<
EOF
ORIG="$TMP/orig.lua"
cp "$CFG" "$ORIG"

blocks() { grep -c '^-- >>> rex-files-sidecar >>>$' "$1"; }
nbackups() { find "$BACKUPS" -type f 2>/dev/null | grep -c .; }

# fake_bin <name> <script body>: a command in $TMP/bin that shadows the real one.
mkdir -p "$TMP/bin"
fake_bin() { printf '#!/bin/bash\n%s\n' "$2" >"$TMP/bin/$1"; chmod +x "$TMP/bin/$1"; }

echo "1. --dry-run changes nothing, and says everything a real run would do"
NEST="$TMP/not/yet/there/init.lua"
out=$("$INSTALL" --config "$NEST" --no-reload --dry-run 2>&1)
check "exit 0" test $? -eq 0
check "creates no directories" test ! -e "$TMP/not"
out=$("$INSTALL" --config "$CFG" --dry-run 2>&1)
check "config unchanged" cmp -s "$CFG" "$ORIG"
check "plugin not copied" test ! -e "$PLUGIN"
check "no backup made" test "$(nbackups)" = 0
check "prints the block it would add" grep -qF -- '-- >>> rex-files-sidecar >>>' <<<"$out"
check "says where the backup would go" grep -qF "$BACKUPS" <<<"$out"
check "says whether it would reload Rex" grep -qE '^  (reload |no reload)' <<<"$out"
check "warns about ctrl+b before anything changes" grep -q 'pane.send_key' <<<"$out"

echo "2. install"
out=$("$INSTALL" --config "$CFG" --no-reload 2>&1)
check "exit 0" test $? -eq 0
check "plugin copied, identical to plugin/init.lua" cmp -s "$PLUGIN" "$ROOT/plugin/init.lua"
check "exactly one managed block" test "$(blocks "$CFG")" = 1
check "block loads the installed copy" grep -qF "dofile(\"$PLUGIN\")" "$CFG"
check "block binds ctrl+b>e by default" grep -qF 'key = "ctrl+b>e"' "$CFG"
check "everything before the block is the original, byte for byte" \
  cmp -s <(head -c "$(wc -c <"$ORIG")" "$CFG") "$ORIG"
check "one backup, identical to the original, outside the config directory" \
  bash -c '[ "$(find "$1" -type f | grep -c .)" = 1 ] && cmp -s "$(find "$1" -type f)" "$2"' _ "$BACKUPS" "$ORIG"
check "rex config check accepts the result" bash -c "REX_CONFIG='$CFG' rex config check >/dev/null 2>&1"
check "warns that ctrl+b alone stops reaching the terminal, and how to keep it" \
  bash -c 'grep -q "ctrl+b>ctrl+b" <<<"$1" && grep -q "pane.send_key" <<<"$1"' _ "$out"
check "the note names your real config, not a temporary file" grep -qF "add this to $CFG:" <<<"$out"

echo "3. install again is idempotent"
"$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "exit 0" test $? -eq 0
check "still exactly one managed block" test "$(blocks "$CFG")" = 1

echo "4. the key is chosen only in the settings line; the block is always the same"
"$INSTALL" --config "$CFG" --no-reload --key "ctrl+b>f" >/dev/null 2>&1
check "--key is no longer an option (exit 2)" test $? -eq 2
check "the block's default is ctrl+b>e" grep -qF 'setup(rex_files_sidecar or { key = "ctrl+b>e" })' "$CFG"
printf 'rex_files_sidecar = {}\n' >"$TMP/nokey.lua"
"$INSTALL" --config "$TMP/nokey.lua" --no-reload >/dev/null 2>&1
check "rex_files_sidecar = {} binds nothing" \
  bash -c 'out=$(REX_CONFIG="$1" rex config check 2>&1) && grep -qx "bindings: 0" <<<"$out" && grep -qx "actions: 1" <<<"$out"' _ "$TMP/nokey.lua"

echo "4b. no ctrl+b warning when the config already passes ctrl+b through"
printf 'rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })\n' >"$TMP/tmux.lua"
out=$("$INSTALL" --config "$TMP/tmux.lua" --no-reload 2>&1)
check "no warning" bash -c '! grep -q "pane.send_key" <<<"$1"' _ "$out"
printf 'rex_files_sidecar = { key = "cmd+shift+e" }\n' >"$TMP/own.lua"
out=$("$INSTALL" --config "$TMP/own.lua" --no-reload 2>&1)
check "no warning when your settings line chooses the key" bash -c '! grep -q "pane.send_key" <<<"$1"' _ "$out"
check "the output says the key comes from your settings" grep -q 'rex_files_sidecar' <<<"$out"

echo "5. a broken plugin is refused before the config is touched"
COPY="$TMP/copy"
mkdir -p "$COPY" && cp -R "$ROOT/scripts" "$ROOT/plugin" "$COPY/"
printf 'error("this plugin is broken")\n' >"$COPY/plugin/init.lua"
cp "$CFG" "$TMP/before-broken.lua"
"$COPY/scripts/install.sh" --config "$CFG" --no-reload >/dev/null 2>&1
check "exit 1" test $? -eq 1
check "config unchanged" cmp -s "$CFG" "$TMP/before-broken.lua"
check "installed plugin unchanged" cmp -s "$PLUGIN" "$ROOT/plugin/init.lua"

echo "6. uninstall restores the original exactly, and keeps files it did not install"
printf 'my notes\n' >"$TMP/rex/plugins/rex-files-sidecar/MINE.txt"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "exit 0" test $? -eq 0
check "config is byte-identical to the original" cmp -s "$CFG" "$ORIG"
check "the installed plugin file is gone" test ! -e "$PLUGIN"
check "a file the user put there is kept" test -f "$TMP/rex/plugins/rex-files-sidecar/MINE.txt"
rm -f "$TMP/rex/plugins/rex-files-sidecar/MINE.txt"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "uninstall again: exit 0" test $? -eq 0

echo "7. install into a config that does not exist yet"
NEW="$TMP/fresh/rex/init.lua"
"$INSTALL" --config "$NEW" --no-reload >/dev/null 2>&1
check "exit 0" test $? -eq 0
check "config created with one block" test "$(blocks "$NEW")" = 1

echo "8. unknown option is a usage error"
"$INSTALL" --bogus >/dev/null 2>&1
check "exit 2" test $? -eq 2

echo "9. markers out of order, nested, or unclosed: refuse and change nothing"
for case in reversed nested unclosed; do
  f="$TMP/markers-$case.lua"
  case $case in
    reversed) printf 'a=1\n-- <<< rex-files-sidecar <<<\nb=2\n-- >>> rex-files-sidecar >>>\nKEEP=3\n' >"$f" ;;
    nested)   printf -- '-- >>> rex-files-sidecar >>>\n-- >>> rex-files-sidecar >>>\nx=1\n-- <<< rex-files-sidecar <<<\nKEEP=3\n-- <<< rex-files-sidecar <<<\n' >"$f" ;;
    unclosed) printf 'a=1\n-- >>> rex-files-sidecar >>>\nKEEP=3\n' >"$f" ;;
  esac
  cp "$f" "$f.orig"
  "$UNINSTALL" --config "$f" --no-reload >/dev/null 2>&1; u=$?
  "$INSTALL" --config "$f" --no-reload >/dev/null 2>&1; i=$?
  check "$case: uninstall and install both exit 1, file unchanged" \
    bash -c '[ "$1" = 1 ] && [ "$2" = 1 ] && cmp -s "$3" "$3.orig"' _ "$u" "$i" "$f"
done

echo "10. a config with Windows (CRLF) line endings is refused, not doubled"
printf 'a=1\r\n' >"$TMP/crlf.lua"; cp "$TMP/crlf.lua" "$TMP/crlf.orig"
"$INSTALL" --config "$TMP/crlf.lua" --no-reload >/dev/null 2>&1
check "exit 1, file unchanged" bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3"' _ $? "$TMP/crlf.lua" "$TMP/crlf.orig"

echo "11. paths that cannot sit safely inside a Lua string are refused"
for name in 'quo"te' 'back\slash' "$(printf 'ta\tb')" "$(printf 'new\nline')"; do
  d="$TMP/$name"
  msg=$("$INSTALL" --config "$d/init.lua" --no-reload 2>&1); s=$?
  check "$(printf '%q' "$name"): refused as an unsafe path, nothing created" \
    bash -c '[ "$1" = 1 ] && [ ! -e "$2" ] && grep -q "safely" <<<"$3"' _ "$s" "$d" "$msg"
done

echo "12. if the config with the block would not register the plugin, nothing is written at all"
cp "$ORIG" "$CFG"; rm -rf "$BACKUPS" "$TMP/rex/plugins"
fake_bin rex "if [[ \"\$*\" == 'config check' ]] && grep -qF -- '-- >>> rex-files-sidecar >>>' \"\${REX_CONFIG:-/dev/null}\" 2>/dev/null; then \"$REAL_REX\" \"\$@\" | sed 's/^actions: .*/actions: 0/'; else exec \"$REAL_REX\" \"\$@\"; fi"
PATH="$TMP/bin:$PATH" "$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "exit 1" test $? -eq 1
check "config untouched" cmp -s "$CFG" "$ORIG"
check "plugin never copied" test ! -e "$PLUGIN"
check "no backup made" test "$(nbackups)" = 0
rm -f "$TMP/bin/rex"

echo "13. a failed reload is reported as such (exit 3), and never starts a server"
cp "$ORIG" "$CFG"
fake_bin rex "for a in \"\$@\"; do [ \"\$a\" = reload ] && { echo \"\$*\" >\"$TMP/reload-args\"; exit 1; }; done; exec \"$REAL_REX\" \"\$@\""
REX_CONFIG="$CFG" PATH="$TMP/bin:$PATH" "$INSTALL" >/dev/null 2>&1
check "exit 3" test $? -eq 3
check "reload was asked not to start a server (--autostart=false)" grep -q -- '--autostart=false' "$TMP/reload-args"
check "the install itself is in place" test "$(blocks "$CFG")" = 1
REX_CONFIG="$CFG" PATH="$TMP/bin:$PATH" "$UNINSTALL" >/dev/null 2>&1
check "uninstall: exit 3 too" test $? -eq 3
rm -f "$TMP/bin/rex"

echo "14. refuses to run as root"
cp "$ORIG" "$CFG"
fake_bin id 'if [ "${1:-}" = -u ]; then echo 0; else exec /usr/bin/id "$@"; fi'
PATH="$TMP/bin:$PATH" "$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "install: exit 1, config unchanged" bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3"' _ $? "$CFG" "$ORIG"
PATH="$TMP/bin:$PATH" "$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "uninstall: exit 1" test $? -eq 1
rm -f "$TMP/bin/id"

echo "15. backups made in the same second do not overwrite each other"
rm -rf "$BACKUPS"; cp "$ORIG" "$CFG"
"$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "two backups" test "$(nbackups)" = 2
check "the empty plugin folders were removed" test ! -e "$TMP/rex/plugins"
check "one of them is still the original" \
  bash -c 'for f in $(find "$1" -type f); do cmp -s "$f" "$2" && exit 0; done; exit 1' _ "$BACKUPS" "$ORIG"

echo "16. checks never put files in the config folder, and a private config stays private"
rm -rf "$TMP/p"; mkdir -p "$TMP/p"; printf 'local token = "SECRET"\n' >"$TMP/p/init.lua"; chmod 600 "$TMP/p/init.lua"
fake_bin rex "[[ \"\$*\" == 'config check' ]] && ls -A \"$TMP/p\" >>\"$TMP/seen\"; exec \"$REAL_REX\" \"\$@\""
PATH="$TMP/bin:$PATH" "$INSTALL" --config "$TMP/p/init.lua" --no-reload >/dev/null 2>&1
check "exit 0" test $? -eq 0
check "only init.lua was in the config folder while checking" bash -c '[ "$(sort -u "$1")" = init.lua ]' _ "$TMP/seen"
check "config is still mode 600" test "$(stat -f %Lp "$TMP/p/init.lua" 2>/dev/null || stat -c %a "$TMP/p/init.lua")" = 600
check "backup folder is private (700)" test "$(stat -f %Lp "$BACKUPS" 2>/dev/null || stat -c %a "$BACKUPS")" = 700
rm -f "$TMP/bin/rex"

echo "17. uninstall --dry-run touches nothing, even an empty plugin folder"
rm -rf "$TMP/d"; mkdir -p "$TMP/d/plugins/rex-files-sidecar"; printf 'a=1\n' >"$TMP/d/init.lua"
"$UNINSTALL" --config "$TMP/d/init.lua" --no-reload --dry-run >/dev/null 2>&1
check "empty plugin folder still there" test -d "$TMP/d/plugins/rex-files-sidecar"

echo "18. uninstall with no config but a leftover plugin removes the plugin"
rm -rf "$TMP/o"; mkdir -p "$TMP/o/plugins/rex-files-sidecar"; cp "$ROOT/plugin/init.lua" "$TMP/o/plugins/rex-files-sidecar/init.lua"
"$UNINSTALL" --config "$TMP/o/init.lua" --no-reload >/dev/null 2>&1
check "exit 0" test $? -eq 0
check "plugin removed" test ! -e "$TMP/o/plugins/rex-files-sidecar/init.lua"

echo "19. nothing is changed when a file cannot be written"
cp "$ORIG" "$CFG"; "$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1; cp "$CFG" "$TMP/installed.lua"
chmod 555 "$TMP/rex/plugins/rex-files-sidecar"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1; s=$?
chmod 755 "$TMP/rex/plugins/rex-files-sidecar"
check "uninstall, plugin folder read-only: exit 1, config unchanged" bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3"' _ "$s" "$CFG" "$TMP/installed.lua"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
chmod 444 "$CFG"
"$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1; s=$?
chmod 644 "$CFG"
check "install, config read-only: exit 1, config unchanged, no plugin" \
  bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3" && [ ! -e "$4" ]' _ "$s" "$CFG" "$ORIG" "$PLUGIN"

echo "20. updating keeps the block where it is"
printf 'a=1\n' >"$TMP/m.lua"
"$INSTALL" --config "$TMP/m.lua" --no-reload >/dev/null 2>&1
printf 'rex.unbind("ctrl+b>e")\n' >>"$TMP/m.lua"
"$INSTALL" --config "$TMP/m.lua" --no-reload >/dev/null 2>&1
check "exit 0" test $? -eq 0
check "the line after the block is still last" test "$(tail -1 "$TMP/m.lua")" = 'rex.unbind("ctrl+b>e")'
check "still one block" test "$(blocks "$TMP/m.lua")" = 1

echo "21. a config that is a symlink (dotfiles) stays a symlink"
rm -rf "$TMP/s"; mkdir -p "$TMP/s/dot"; printf 'a=1\n' >"$TMP/s/dot/rex.lua"; ln -s "$TMP/s/dot/rex.lua" "$TMP/s/init.lua"
"$INSTALL" --config "$TMP/s/init.lua" --no-reload >/dev/null 2>&1
check "install: still a symlink, target has the block" bash -c '[ -L "$1" ] && grep -qF -- "-- >>> rex-files-sidecar >>>" "$2"' _ "$TMP/s/init.lua" "$TMP/s/dot/rex.lua"
"$UNINSTALL" --config "$TMP/s/init.lua" --no-reload >/dev/null 2>&1
check "uninstall: still a symlink, target restored" bash -c '[ -L "$1" ] && [ "$(cat "$2")" = "a=1" ]' _ "$TMP/s/init.lua" "$TMP/s/dot/rex.lua"

echo "22. settings live outside the block, and updates keep them"
printf 'rex_files_sidecar = { key = "ctrl+b>g", ratio = 0.6 }\n' >"$TMP/k.lua"
"$INSTALL" --config "$TMP/k.lua" --no-reload >/dev/null 2>&1
check "the config with a settings table loads, with one binding" \
  bash -c 'out=$(REX_CONFIG="$1" rex config check 2>&1) && grep -qx "bindings: 1" <<<"$out"' _ "$TMP/k.lua"
"$INSTALL" --config "$TMP/k.lua" --no-reload >/dev/null 2>&1
check "update: exit 0" test $? -eq 0
check "the settings line is untouched" test "$(head -1 "$TMP/k.lua")" = 'rex_files_sidecar = { key = "ctrl+b>g", ratio = 0.6 }'

echo "23. a block edited by hand is not overwritten without --replace-block"
sed -i.bak 's/setup(rex_files_sidecar or/setup({ yazi = "\/opt\/y" } or/' "$TMP/k.lua"; rm -f "$TMP/k.lua.bak"; cp "$TMP/k.lua" "$TMP/k.edited"
out=$("$INSTALL" --config "$TMP/k.lua" --no-reload 2>&1); s=$?
check "install: exit 1, file unchanged, explains --replace-block" \
  bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3" && grep -q -- "--replace-block" <<<"$4"' _ "$s" "$TMP/k.lua" "$TMP/k.edited" "$out"
"$INSTALL" --config "$TMP/k.lua" --no-reload --replace-block >/dev/null 2>&1
check "with --replace-block: exit 0, edit replaced" bash -c '[ "$1" = 0 ] && ! grep -q "/opt/y" "$2"' _ $? "$TMP/k.lua"

echo "24. impossible targets are refused before anything is written"
mkdir -p "$TMP/t1/rex"
"$INSTALL" --config "$TMP/t1/rex" --no-reload >/dev/null 2>&1; s=$?
check "config path is a folder: exit 1, no plugin written anywhere" bash -c '[ "$1" = 1 ] && [ ! -e "$2/plugins" ]' _ "$s" "$TMP/t1"
mkdir -p "$TMP/t2"; ln -s "$TMP/t2/missing/init.lua" "$TMP/t2/init.lua"
"$INSTALL" --config "$TMP/t2/init.lua" --no-reload >/dev/null 2>&1; s=$?
check "config is a symlink to a missing folder: exit 1, no plugin" bash -c '[ "$1" = 1 ] && [ ! -e "$2/plugins" ]' _ "$s" "$TMP/t2"
mkdir -p "$TMP/t3/plugins/rex-files-sidecar/init.lua"; printf 'a=1\n' >"$TMP/t3/init.lua"; cp "$TMP/t3/init.lua" "$TMP/t3.orig"
"$INSTALL" --config "$TMP/t3/init.lua" --no-reload >/dev/null 2>&1; s=$?
check "plugin path is a folder: exit 1, config unchanged" bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3"' _ "$s" "$TMP/t3/init.lua" "$TMP/t3.orig"
rm -rf "$TMP/state-ro"; mkdir -p "$TMP/state-ro/rex-files-sidecar/backups"; chmod 500 "$TMP/state-ro/rex-files-sidecar/backups"
cp "$ORIG" "$CFG"; "$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1; cp "$CFG" "$TMP/installed2.lua"
XDG_STATE_HOME="$TMP/state-ro" "$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1; s=$?
chmod 700 "$TMP/state-ro/rex-files-sidecar/backups"
check "uninstall with no place for a backup: exit 1, config and plugin unchanged" \
  bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3" && [ -f "$4" ]' _ "$s" "$CFG" "$TMP/installed2.lua" "$PLUGIN"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1

echo "25. install then uninstall on a machine with no config leaves no config file behind"
"$INSTALL" --config "$TMP/none/rex/init.lua" --no-reload >/dev/null 2>&1
"$UNINSTALL" --config "$TMP/none/rex/init.lua" --no-reload >/dev/null 2>&1
check "no init.lua left" test ! -e "$TMP/none/rex/init.lua"

echo "26. a temp folder path with a backslash does not break the update"
mkdir -p "$TMP/bs\x41"; cp "$ORIG" "$CFG"; "$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
cp "$CFG" "$TMP/bs-before.lua"
TMPDIR="$TMP/bs\x41/" "$INSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
check "exit 0 and block unchanged" bash -c '[ "$1" = 0 ] && cmp -s "$2" "$3"' _ $? "$CFG" "$TMP/bs-before.lua"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1

echo "27. a block from 0.1/0.2 (or edited by hand): stop, and never echo its Lua back as advice"
printf 'a=1\n\n-- >>> rex-files-sidecar >>>\ndo\n  local ok, err = pcall(function()\n    dofile("/x/init.lua").setup(require("untrusted.thing"))\n  end)\nend\n-- <<< rex-files-sidecar <<<\n' >"$TMP/old.lua"
cp "$TMP/old.lua" "$TMP/old.orig"
out=$("$INSTALL" --config "$TMP/old.lua" --no-reload 2>&1); s=$?
check "exit 1, file unchanged" bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3"' _ "$s" "$TMP/old.lua" "$TMP/old.orig"
check "points to --dry-run --replace-block" grep -qF -- '--dry-run --replace-block' <<<"$out"
check "does not suggest any line built from the old block" bash -c '! grep -q "untrusted" <<<"$1"' _ "$out"
out=$("$INSTALL" --config "$TMP/old.lua" --no-reload --replace-block 2>&1); s=$?
check "--replace-block: exit 0, never adds a settings line, never echoes the old Lua" \
  bash -c '[ "$1" = 0 ] && ! grep -q "^rex_files_sidecar" "$2" && ! grep -q "untrusted" <<<"$3"' _ "$s" "$TMP/old.lua" "$out"

echo "28. two blocks in one config are refused"
printf -- '-- >>> rex-files-sidecar >>>\n-- <<< rex-files-sidecar <<<\n-- >>> rex-files-sidecar >>>\n-- <<< rex-files-sidecar <<<\n' >"$TMP/two.lua"; cp "$TMP/two.lua" "$TMP/two.orig"
"$INSTALL" --config "$TMP/two.lua" --no-reload --replace-block >/dev/null 2>&1; s=$?
check "exit 1, file unchanged" bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3"' _ "$s" "$TMP/two.lua" "$TMP/two.orig"

echo "29. the same config named another way (./init.lua) is not mistaken for an edited block"
mkdir -p "$TMP/rel"; printf 'a=1\n' >"$TMP/rel/init.lua"
"$INSTALL" --config "$TMP/rel/init.lua" --no-reload >/dev/null 2>&1
(cd "$TMP/rel" && "$INSTALL" --config ./init.lua --no-reload >/dev/null 2>&1); s=$?
check "exit 0" test "$s" -eq 0

echo "30. the same command twice is fine, even for a new folder named in an unusual way"
mkdir -p "$TMP/w"
(cd "$TMP/w" && "$INSTALL" --config ../newdir/init.lua --no-reload >/dev/null 2>&1 && "$INSTALL" --config ../newdir/init.lua --no-reload >/dev/null 2>&1); s=$?
check "../newdir/init.lua: both runs exit 0" test "$s" -eq 0
"$INSTALL" --config "$TMP/cfg2//rex/init.lua" --no-reload >/dev/null 2>&1 && "$INSTALL" --config "$TMP/cfg2//rex/init.lua" --no-reload >/dev/null 2>&1; s=$?
check "cfg2//rex/init.lua: both runs exit 0" test "$s" -eq 0
check "the block names a clean path" grep -qF "dofile(\"$TMP/cfg2/rex/plugins/rex-files-sidecar/init.lua\")" "$TMP/cfg2/rex/init.lua"

echo "31. a CDPATH in the environment does not break the scripts"
mkdir -p "$TMP/cd1"; printf 'a=1\n' >"$TMP/cd1/init.lua"
(cd "$ROOT" && CDPATH=".:$TMP" scripts/install.sh --config "$TMP/cd1/init.lua" --no-reload >/dev/null 2>&1); s=$?
check "install (called as scripts/install.sh): exit 0" test "$s" -eq 0
(cd "$ROOT" && CDPATH=".:$TMP" scripts/uninstall.sh --config "$TMP/cd1/init.lua" --no-reload >/dev/null 2>&1); s=$?
check "uninstall: exit 0, config back to a=1" bash -c '[ "$1" = 0 ] && [ "$(cat "$2")" = "a=1" ]' _ "$s" "$TMP/cd1/init.lua"

echo "32. odd paths go exactly where they say, or are refused"
mkdir -p "$TMP/gl/cwd/foo" "$TMP/gl/new"
(cd "$TMP/gl/cwd" && "$INSTALL" --config "$TMP/gl/new/f*/init.lua" --no-reload >/dev/null 2>&1); s=$?
check "a * in a new folder name is not expanded against the current folder" \
  bash -c '[ "$1" = 0 ] && [ -f "$2/new/f*/init.lua" ] && [ ! -e "$2/new/foo" ]' _ "$s" "$TMP/gl"
(cd "$TMP" && "$UNINSTALL" --config "$TMP/gl/new/f*/init.lua" --no-reload >/dev/null 2>&1); s=$?
check "uninstall from another folder finds the same file" bash -c '[ "$1" = 0 ] && [ ! -e "$2/new/f*/plugins/rex-files-sidecar/init.lua" ]' _ "$s" "$TMP/gl"
mkdir -p "$TMP/lock"; chmod 000 "$TMP/lock"
"$INSTALL" --config "$TMP/lock/sub/init.lua" --no-reload >/dev/null 2>&1; s=$?
chmod 755 "$TMP/lock"
check "a folder that can't be entered: exit 1, nothing written" bash -c '[ "$1" = 1 ] && [ ! -e "$2/lock/sub" ]' _ "$s" "$TMP"
"$INSTALL" --config "$TMP/trail"$'\n'"/init.lua" --no-reload >/dev/null 2>&1; s=$?
check "a newline at the end of a new folder name is refused, not silently dropped" \
  bash -c '[ "$1" = 1 ] && [ ! -e "$2/trail" ]' _ "$s" "$TMP"
printf 'x\n' >"$TMP/afile"
"$INSTALL" --config "$TMP/afile/../init2.lua" --no-reload >/dev/null 2>&1; s=$?
check "a path through a regular file is refused" bash -c '[ "$1" = 1 ] && [ ! -e "$2/init2.lua" ]' _ "$s" "$TMP"
mkdir -p "$TMP/sl/real/deep"; ln -s "$TMP/sl/real/deep" "$TMP/sl/link"
"$INSTALL" --config "$TMP/sl/link/../nocfg/init.lua" --no-reload >/dev/null 2>&1; s=$?
check "symlink then ..: written where the system resolves it (real/nocfg)" \
  bash -c '[ "$1" = 0 ] && [ -f "$2/real/nocfg/init.lua" ] && [ ! -e "$2/nocfg" ]' _ "$s" "$TMP/sl"

echo "33. a relative path from a folder that was deleted is refused, not taken from /"
mkdir -p "$TMP/gone"
out=$(cd "$TMP/gone" && rmdir "$TMP/gone" && "$INSTALL" --config sub/init.lua --no-reload --dry-run 2>&1); s=$?
check "exit 1 (even for --dry-run), no plan for /sub" bash -c '[ "$1" = 1 ] && ! grep -q " /sub/init.lua" <<<"$2"' _ "$s" "$out"

# fixture <name> <config path>: a config as an older or newer version wrote it, with the plugin path filled in.
fixture() { mkdir -p "$(dirname "$2")"; sed "s|@PLUGIN@|$(dirname "$2")/plugins/rex-files-sidecar/init.lua|" "$ROOT/tests/fixtures/$1" >"$2"; }

echo "34. backward: a config written by 0.3.0 is upgraded without --replace-block"
fixture written-by-0.3.0.lua "$TMP/b03/init.lua"
out=$("$INSTALL" --config "$TMP/b03/init.lua" --no-reload 2>&1); s=$?
check "exit 0" test "$s" -eq 0
check "says it upgraded a block written by 0.3" grep -q '0\.3' <<<"$out"
check "the block now carries the current format" grep -q '^-- rex-files-sidecar block format: ' "$TMP/b03/init.lua"
check "the settings line above the block is untouched" grep -qx 'rex_files_sidecar = { key = "ctrl+b>g" }' "$TMP/b03/init.lua"
"$UNINSTALL" --config "$TMP/b03/init.lua" --no-reload >/dev/null 2>&1
check "uninstall afterwards leaves the user's lines" \
  test "$(cat "$TMP/b03/init.lua")" = "$(printf 'a=1\nrex_files_sidecar = { key = "ctrl+b>g" }')"

echo "35. backward: uninstall straight from a 0.3.0 config"
fixture written-by-0.3.0.lua "$TMP/u03/init.lua"
"$UNINSTALL" --config "$TMP/u03/init.lua" --no-reload >/dev/null 2>&1; s=$?
check "exit 0, block gone" bash -c '[ "$1" = 0 ] && ! grep -q "rex-files-sidecar >>>" "$2"' _ "$s" "$TMP/u03/init.lua"

echo "36. forward: a block from a newer version is left alone by install, but uninstall can remove it"
fixture written-by-future.lua "$TMP/fut/init.lua"; cp "$TMP/fut/init.lua" "$TMP/fut.orig"
out=$("$INSTALL" --config "$TMP/fut/init.lua" --no-reload 2>&1); s=$?
check "install: exit 1, file unchanged" bash -c '[ "$1" = 1 ] && cmp -s "$2" "$3"' _ "$s" "$TMP/fut/init.lua" "$TMP/fut.orig"
check "install says it was written by a newer version (not 'edited by hand')" \
  bash -c 'grep -q "newer version" <<<"$1" && ! grep -q "edited by" <<<"$1"' _ "$out"
"$UNINSTALL" --config "$TMP/fut/init.lua" --no-reload >/dev/null 2>&1; s=$?
check "uninstall: exit 0, block removed (the markers are the stable contract)" \
  bash -c '[ "$1" = 0 ] && [ "$(cat "$2")" = "a=1" ]' _ "$s" "$TMP/fut/init.lua"

echo "37. Rex version: an API revision other than the tested one gets a note, not a failure"
fake_bin rex "if [ \"\$1\" = version ]; then echo 'rex 0.9.0'; echo 'api: revision 20 (supports 0 to 20)'; exit 0; fi; exec \"$REAL_REX\" \"\$@\""
cp "$ORIG" "$CFG"
out=$(PATH="$TMP/bin:$PATH" "$INSTALL" --config "$CFG" --no-reload 2>&1); s=$?
check "older Rex: exit 0, note names the tested revision" bash -c '[ "$1" = 0 ] && grep -q "revision 31" <<<"$2"' _ "$s" "$out"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
rm -f "$TMP/bin/rex"
out=$("$INSTALL" --config "$CFG" --no-reload 2>&1)
check "the tested revision: no note" bash -c '! grep -q "revision 31" <<<"$1"' _ "$out"
"$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1

echo "38. a Rex whose 'rex version' fails still installs, with a note"
fake_bin rex "if [ \"\$1\" = version ]; then echo 'unknown command' >&2; exit 1; fi; exec \"$REAL_REX\" \"\$@\""
cp "$ORIG" "$CFG"
out=$(PATH="$TMP/bin:$PATH" "$INSTALL" --config "$CFG" --no-reload 2>&1); s=$?
check "exit 0, and says it couldn't read the revision" bash -c '[ "$1" = 0 ] && grep -q "couldn.t read" <<<"$2"' _ "$s" "$out"
PATH="$TMP/bin:$PATH" "$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
rm -f "$TMP/bin/rex"

echo "39. a format number too big for the shell is still 'newer version', with no shell error"
fixture written-by-future.lua "$TMP/big/init.lua"
sed -i.bak 's/block format: 99$/block format: 99999999999999999999/' "$TMP/big/init.lua"; rm -f "$TMP/big/init.lua.bak"
out=$("$INSTALL" --config "$TMP/big/init.lua" --no-reload 2>&1); s=$?
check "exit 1, says newer version, no 'integer expression' error" \
  bash -c '[ "$1" = 1 ] && grep -q "newer version" <<<"$2" && ! grep -q "integer" <<<"$2"' _ "$s" "$out"

echo "40. a huge API revision gives a 'newer' note and no shell error"
fake_bin rex "if [ \"\$1\" = version ]; then echo 'api: revision 99999999999999999999 (supports 0 to 99999999999999999999)'; exit 0; fi; exec \"$REAL_REX\" \"\$@\""
cp "$ORIG" "$CFG"
out=$(PATH="$TMP/bin:$PATH" "$INSTALL" --config "$CFG" --no-reload 2>&1); s=$?
check "exit 0, 'newer than' note, no 'integer expression'" \
  bash -c '[ "$1" = 0 ] && grep -q "newer than" <<<"$2" && ! grep -q "integer" <<<"$2"' _ "$s" "$out"
PATH="$TMP/bin:$PATH" "$UNINSTALL" --config "$CFG" --no-reload >/dev/null 2>&1
rm -f "$TMP/bin/rex"

echo "41. an explicit empty --config is refused (it must not fall back to the real config)"
"$INSTALL" --config "" --no-reload --dry-run >/dev/null 2>&1; s1=$?
"$UNINSTALL" --config "" --no-reload --dry-run >/dev/null 2>&1; s2=$?
check "install and uninstall: exit 2" bash -c '[ "$1" = 2 ] && [ "$2" = 2 ]' _ "$s1" "$s2"

echo "0. the real config was not touched"
check "$REAL_CONFIG sha256 unchanged" test "$(real_sum)" = "$real_before"

echo
echo "Result: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
