#!/bin/bash
# End-to-end smoke test. Runs only against the DEV server, and checks PROD was not touched.
#
#   scripts/dev.sh up      # start the DEV server first
#   tests/smoke.sh         # exit 0 when every check passes, 1 otherwise
#
# Checks:
#   1. the action is registered and ctrl+b e is bound to it
#   2. first toggle opens one sidebar in this tab: 30% wide, running yazi, in the pane's directory
#   3. second toggle closes it
#   4. toggling from inside the sidebar closes it too
#   5. three toggles sent at once leave at most one sidebar
#   6. every tab has its own sidebar
#   7. in a tab already split top/bottom, the sidebar runs the full height on the right
#   8. with no yazi installed, the sidebar explains how to get it instead of vanishing
#   0. PROD guard: your real config file and Rex server pid/instance are the same before and after
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEV="$ROOT/scripts/dev.sh"
PROD_CONFIG="${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"
LABEL="rex-files-sidecar-dev"
ACTION="files_toggle"

pass=0
fail=0
ok()  { pass=$((pass + 1)); printf '  \033[32mPASS\033[0m %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf '  \033[31mFAIL\033[0m %s\n' "$*"; }
jq_quiet() { jq "$@" >/dev/null; }  # for jq -e: keep the exit status, drop the printed "true"
check() { # check "description" command...
  local desc=$1; shift
  if "$@"; then ok "$desc"; else bad "$desc"; fi
}

prod_fingerprint() {
  if [ -f "$PROD_CONFIG" ]; then shasum -a 256 "$PROD_CONFIG" | cut -d' ' -f1; else echo "no config"; fi
  rex --autostart=false server status 2>/dev/null | grep -E '^(pid|instance):'
}

# --- setup ------------------------------------------------------------------
if ! "$DEV" status >/dev/null 2>&1 || ! "$DEV" rex ls --json >/dev/null 2>&1; then
  echo "The DEV server is not running. Start it first: scripts/dev.sh up"
  exit 2
fi
prod_before=$(prod_fingerprint)

FIX=$(mktemp -d "${TMPDIR:-/tmp}/rex-files-smoke.XXXXXX")
FIX=$(cd "$FIX" && pwd -P)
mkdir -p "${FIX}/src"
printf '# hello\n' >"${FIX}/README.md"

created=$("$DEV" rex new SmokeTest -c "$FIX" --json) || { echo "could not create a session on DEV"; exit 1; }
SID=$(jq -r .session_id <<<"$created")
WIN=$(jq -r '.initial_windows[0].window_id' <<<"$created")
LEFT=$(jq -r '.initial_windows[0].block_ids[0]' <<<"$created")
cleanup() { "$DEV" rex kill "$SID" >/dev/null 2>&1; rm -rf "$FIX"; }
trap cleanup EXIT

api() { "$DEV" rex api call -s "$SID" "$@"; }
toggle() { # toggle <block_id> [action]
  api client.action "$(jq -nc --arg s "$SID" --arg b "$1" --arg a "${2:-$ACTION}" \
    '{action:$a, session_id:$s, block_id:$b, origin:"key"}')" >/dev/null 2>&1
}
sidebars() { # sidebars [window_id] -> sidebar block ids, one per line
  api session.list_blocks "$(jq -nc --arg s "$SID" '{session_id:$s}')" |
    jq -r --arg l "$LABEL" --arg w "${1:-}" \
      '.blocks[] | select(.label == $l and ($w == "" or .window_id == $w)) | .block_id'
}
count() { sidebars "${1:-}" | grep -c . ; }
wait_count() { # wait_count <expected> [window_id]: waits up to 3 seconds
  local i=0
  while [ "$(count "${2:-}")" != "$1" ] && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  [ "$(count "${2:-}")" = "$1" ]
}
after_width() { # the sidebar's width (third value of its layout rect)
  "$DEV" rex session inspect "$SID" --json |
    jq -r --arg w "$WIN" --arg b "$1" \
      '.windows[] | select(.window_id == $w) | .layers[0].layout
       | .. | objects | select(.block_id? == $b) | .rect[2]'
}
front_name() { "$DEV" rex block call -s "$SID" -b "$1" process 2>/dev/null | jq -r '.foreground.name // empty'; }
front_cwd()  { "$DEV" rex block call -s "$SID" -b "$1" process 2>/dev/null | jq -r '.foreground.cwd // empty'; }

# wait for the left shell to start (its cwd is known)
for _ in $(seq 30); do [ "$(front_cwd "$LEFT")" = "$FIX" ] && break; sleep 0.1; done

echo "environment: DEV ($("$DEV" rex server status 2>/dev/null | grep '^listener' | cut -d' ' -f2))"
echo "fixture directory: $FIX"

# --- 1 ---------------------------------------------------------------------
echo "1. registration"
check "$ACTION is in DEV's action list" \
  bash -c "'$DEV' rex actions --json | jq -e --arg a '$ACTION' '.actions[] | select(.name == \$a)' >/dev/null"

check "ctrl+b e is bound to $ACTION" \
  bash -c "'$DEV' rex keymap 2>/dev/null | grep -qE '^ctrl\+b e +$ACTION( |\$)'"

# --- 2 ---------------------------------------------------------------------
echo "2. first toggle opens"
toggle "$LEFT"
check "one sidebar in this tab" wait_count 1 "$WIN"
SB=$(sidebars "$WIN" | head -1)
if [ -n "$SB" ]; then
  w=$(after_width "$SB")
  check "about 30% wide (got ${w})" awk -v w="$w" 'BEGIN { exit !(w > 0.29 && w < 0.31) }'
  for _ in $(seq 50); do [ "$(front_name "$SB")" = "yazi" ] && break; sleep 0.1; done
  check "it runs yazi (got $(front_name "$SB"))" test "$(front_name "$SB")" = "yazi"
  check "yazi starts in the pane's directory (${FIX})" test "$(front_cwd "$SB")" = "$FIX"
  screen=$("$DEV" rex capture -s "$SID" -b "$SB" --trim 2>/dev/null)
  check "README.md is on screen" grep -q "README.md" <<<"$screen"
else
  bad "no sidebar; skipped the width, yazi and directory checks"
fi

# --- 3 ---------------------------------------------------------------------
echo "3. second toggle closes"
toggle "$LEFT"
check "the sidebar is gone (0 left)" wait_count 0 "$WIN"

# --- 4 ---------------------------------------------------------------------
echo "4. toggling from inside the sidebar closes it"
toggle "$LEFT"
wait_count 1 "$WIN"
SB=$(sidebars "$WIN" | head -1)
if [ -n "$SB" ]; then
  toggle "$SB"
  check "closed when toggled from the sidebar itself" wait_count 0 "$WIN"
else
  bad "no sidebar opened; cannot test"
fi

# --- 5 ---------------------------------------------------------------------
echo "5. three toggles at once"
toggle "$LEFT" & toggle "$LEFT" & toggle "$LEFT" & wait
sleep 0.5
n=$(count "$WIN")
check "at most one sidebar (got ${n})" test "$n" -le 1
for b in $(sidebars); do api block.close "$(jq -nc --arg s "$SID" --arg b "$b" '{session_id:$s, block_id:$b}')" >/dev/null; done

# --- 6 ---------------------------------------------------------------------
echo "6. one sidebar per tab"
w2=$("$DEV" rex window new Second -s "$SID" -c "${FIX}/src" --json)
WIN2=$(jq -r .window_id <<<"$w2")
LEFT2=$(jq -r '.block_ids[0]' <<<"$w2")
for _ in $(seq 30); do [ -n "$(front_cwd "$LEFT2")" ] && break; sleep 0.1; done
toggle "$LEFT"
wait_count 1 "$WIN"
toggle "$LEFT2"
check "the second tab gets its own sidebar" wait_count 1 "$WIN2"
check "the first tab's sidebar is still open" test "$(count "$WIN")" = 1
SB2=$(sidebars "$WIN2" | head -1)
for _ in $(seq 50); do [ "$(front_cwd "${SB2:-none}")" = "${FIX}/src" ] && break; sleep 0.1; done
check "the second tab's sidebar is in src/" test "$(front_cwd "${SB2:-none}")" = "${FIX}/src"

# --- 7 ---------------------------------------------------------------------
echo "7. in a tab split top/bottom, the sidebar spans the full height"
w3=$("$DEV" rex window new Third -s "$SID" -c "$FIX" --json)
WIN3=$(jq -r .window_id <<<"$w3")
TOP3=$(jq -r '.block_ids[0]' <<<"$w3")
BOT3=$("$DEV" rex split -s "$SID" -b "$TOP3" --split=below -c "$FIX" --focus=false --json | jq -r '.block_ids[0]')
for _ in $(seq 30); do [ -n "$(front_cwd "$BOT3")" ] && break; sleep 0.1; done
toggle "$BOT3"
wait_count 1 "$WIN3"
SB3=$(sidebars "$WIN3" | head -1)
rect=$("$DEV" rex session inspect "$SID" --json |
  jq -c --arg w "$WIN3" --arg b "${SB3:-none}" \
    '.windows[] | select(.window_id == $w) | .layers[0].layout | .. | objects | select(.block_id? == $b) | .rect')
check "sidebar rect = [0.7, 0, 0.3, 1] (got ${rect})" \
  jq_quiet -en --argjson r "${rect:-null}" '$r != null and ($r[0] > 0.69 and $r[0] < 0.71) and $r[1] == 0 and $r[3] == 1'

# --- 8 ---------------------------------------------------------------------
echo "8. without yazi, the sidebar explains how to install it"
# dev/init.lua also registers files_toggle_noyazi: yazi points at a missing program, label rex-files-dev-noyazi
toggle "$LEFT" files_toggle_noyazi
NY=""
for _ in $(seq 30); do
  NY=$(api session.list_blocks "$(jq -nc --arg s "$SID" '{session_id:$s}')" |
    jq -r '.blocks[] | select(.label == "rex-files-dev-noyazi") | .block_id' | head -1)
  [ -n "$NY" ] && break; sleep 0.1
done
msg=""
for _ in $(seq 50); do
  msg=$("$DEV" rex capture -s "$SID" -b "${NY:-none}" --trim 2>/dev/null)
  grep -q "yazi was not found" <<<"$msg" && break; sleep 0.1
done
check "the pane says yazi was not found and links the install page" \
  bash -c 'grep -q "yazi was not found" <<<"$1" && grep -q "yazi-rs.github.io" <<<"$1"' _ "$msg"
[ -n "$NY" ] && api block.close "$(jq -nc --arg s "$SID" --arg b "$NY" '{session_id:$s, block_id:$b}')" >/dev/null 2>&1

# --- 0 ---------------------------------------------------------------------
echo "0. PROD guard"
prod_after=$(prod_fingerprint)
check "PROD config and server pid/instance unchanged" test "$prod_before" = "$prod_after"

echo
echo "Result: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
