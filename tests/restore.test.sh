#!/bin/bash
# Restart test: after Rex restarts and restores its sessions, an open sidebar comes back as a plain
# shell (Rex doesn't rerun the command). The key must still close it.
#
#   tests/restore.test.sh        # exit 0 when every check passes
#
# Runs its own temporary Rex server (in a temp folder, with --restore=true, using dev/init.lua),
# stops it at the end, and never talks to your everyday Rex.
set -u
unset CDPATH

ROOT=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '  \033[32mPASS\033[0m %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf '  \033[31mFAIL\033[0m %s\n' "$*"; }
check() { local d=$1; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

# A failed mktemp must stop here: with an empty name, cd "" stays put and the cleanup trap would delete the current folder.
T=$(mktemp -d "${TMPDIR:-/tmp}/rfs-restore.XXXXXX") || { echo "can't make a temp folder"; exit 2; }
T=$(cd "$T" && pwd -P) || exit 2
trap 'rm -rf "$T"' EXIT              # replaced below by one that also stops the server
U="unix://$T/s.sock"
[ ${#U} -lt 100 ] || { echo "temp path too long for a Unix socket: $T"; exit 2; }
R() { env -u REX_BLOCK -u REX_SESSION -u REX_SERVER -u REX_CLIENT rex -S "$U" --autostart=false "$@"; }
start() {
  nohup env -u REX_BLOCK -u REX_SESSION -u REX_SERVER -u REX_CLIENT \
    rex server run --listen "$U" --config "$ROOT/dev/init.lua" --state-dir "$T/state" --restore=true \
    >>"$T/server.log" 2>&1 &
  echo $! >"$T/pid"
  for _ in $(seq 50); do R server status >/dev/null 2>&1 && return 0; sleep 0.1; done
  echo "the temporary Rex server didn't start; see $T/server.log"; return 1
}
stop() {
  R server stop >/dev/null 2>&1
  for _ in $(seq 50); do kill -0 "$(cat "$T/pid")" 2>/dev/null || return 0; sleep 0.1; done
  kill "$(cat "$T/pid")" 2>/dev/null
}
cleanup() { stop; rm -rf "$T"; }
trap cleanup EXIT

LABEL=rex-files-sidecar-dev
start || exit 2
created=$(R new Restore -c "$T" --json)
SID=$(jq -r .session_id <<<"$created")
LEFT=$(jq -r '.initial_windows[0].block_ids[0]' <<<"$created")
toggle() { R api call -s "$SID" client.action "$(jq -nc --arg s "$SID" --arg b "$LEFT" '{action:"files_toggle",session_id:$s,block_id:$b,origin:"key"}')" >/dev/null 2>&1; }
count() { R api call -s "$SID" session.list_blocks "$(jq -nc --arg s "$SID" '{session_id:$s}')" | jq --arg l "$LABEL" '[.blocks[] | select(.label == $l)] | length'; }
wait_count() { for _ in $(seq 30); do [ "$(count)" = "$1" ] && return 0; sleep 0.1; done; [ "$(count)" = "$1" ]; }
for _ in $(seq 30); do [ -n "$(R block call -s "$SID" -b "$LEFT" process 2>/dev/null | jq -r '.foreground.cwd // empty')" ] && break; sleep 0.1; done

echo "1. before the restart"
toggle
check "the sidebar opened" wait_count 1

echo "2. restart Rex (sessions restored)"
stop; start || exit 2
check "the sidebar pane came back (Rex restores it as a plain shell)" wait_count 1

echo "3. press the key"
toggle
check "the restored sidebar is closed, not left behind beside a new one" wait_count 0

echo
echo "Result: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
