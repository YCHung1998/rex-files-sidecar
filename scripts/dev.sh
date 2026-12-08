#!/bin/sh
# Development environment (DEV): a second, separate Rex server that never touches your real one (PROD).
#
#   PROD = the Rex you use every day: its server socket under ~/Library/Application Support/rex
#          (macOS), config ~/.config/rex/init.lua.
#   DEV  = the server this script starts: socket, config and state all live in this checkout
#          (.dev/ and dev/init.lua). It saves no sessions, so every start is clean.
#
# Usage:
#   scripts/dev.sh up        start the DEV server (does nothing if it is already running)
#   scripts/dev.sh down      stop the DEV server (only the one this script started)
#   scripts/dev.sh status    show PROD and DEV side by side
#   scripts/dev.sh check     run `rex config check` on dev/init.lua (no server needed)
#   scripts/dev.sh reload    make the DEV server read dev/init.lua again
#   scripts/dev.sh rex ...   run any rex command against DEV, e.g. scripts/dev.sh rex ls
#
# Why PROD stays safe:
#   - Every call passes -S <DEV socket> and --autostart=false. If DEV is down, rex fails;
#     it does not fall back to your PROD server (checked against Rex 1.0.1).
#   - Before each command it asks the server for its listener and stops unless it is DEV's socket.
#   - `down` kills only the pid it recorded, and only if that process is `rex server run` with
#     exactly DEV's --listen argument. It never runs `rex server stop`.
set -eu

unset CDPATH   # with CDPATH set, cd prints the folder and breaks $(cd ... && pwd)
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEV_DIR="$ROOT/.dev"
DEV_SOCK="$DEV_DIR/rex.sock"
DEV_URL="unix://$DEV_SOCK"
DEV_CONFIG="$ROOT/dev/init.lua"
DEV_STATE="$DEV_DIR/state"
DEV_LOG="$DEV_DIR/server.log"
DEV_PID="$DEV_DIR/server.pid"
PROD_CONFIG="${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"

say() { printf '%s\n' "$*" >&2; }

# The DEV server we started: alive, and its command line has exactly our --listen argument.
dev_pid() {
  [ -f "$DEV_PID" ] || return 1
  pid=$(cat "$DEV_PID")
  ps -p "$pid" -o command= 2>/dev/null | grep -qF -- "server run --listen $DEV_URL " || return 1
  printf '%s\n' "$pid"
}

# True only when the DEV server answers and its listener is DEV's socket.
dev_alive() {
  out=$(rex -S "$DEV_URL" --autostart=false server status 2>/dev/null) || return 1
  printf '%s\n' "$out" | grep -q "^listener: $DEV_URL " || return 1
}

dev_rex() {
  if ! dev_alive; then
    say "[DEV] not running (or not answering on $DEV_SOCK). Start it: scripts/dev.sh up"
    exit 3
  fi
  # REX_BLOCK / REX_SESSION name things on PROD; they only confuse DEV, so drop them.
  env -u REX_BLOCK -u REX_SESSION -u REX_SERVER -u REX_CLIENT \
    rex -S "$DEV_URL" --autostart=false "$@"
}

cmd=${1:-status}
[ $# -gt 0 ] && shift

case "$cmd" in
  up)
    if dev_alive; then say "[DEV] already running: $DEV_URL"; exit 0; fi
    # A Unix socket path must stay under ~104 bytes on macOS.
    [ ${#DEV_SOCK} -lt 100 ] || { say "[DEV] socket path too long for Unix sockets: $DEV_SOCK"; exit 1; }
    if old=$(dev_pid); then
      say "[DEV] pid $old is still running but not answering; stop it first: scripts/dev.sh down"
      exit 1
    fi
    umask 077   # socket, log and state readable by you only
    mkdir -p "$DEV_DIR" "$DEV_STATE"
    rm -f "$DEV_SOCK"
    nohup env -u REX_BLOCK -u REX_SESSION -u REX_SERVER -u REX_CLIENT \
      rex server run \
        --listen "$DEV_URL" \
        --config "$DEV_CONFIG" \
        --state-dir "$DEV_STATE" \
        --restore=false \
        --max-sessions 4 \
        >"$DEV_LOG" 2>&1 &
    echo $! >"$DEV_PID"
    i=0
    while ! dev_alive; do
      i=$((i + 1))
      if [ "$i" -gt 50 ]; then say "[DEV] did not start within 5 seconds; see $DEV_LOG"; exit 1; fi
      sleep 0.1
    done
    say "[DEV] started: pid $(cat "$DEV_PID"), $DEV_URL"
    ;;
  down)
    if [ ! -f "$DEV_PID" ]; then say "[DEV] no pid file; nothing to stop"; exit 0; fi
    if pid=$(dev_pid); then
      kill "$pid"
      i=0
      while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 50 ]; do i=$((i + 1)); sleep 0.1; done
      say "[DEV] stopped pid $pid"
    else
      say "[DEV] pid $(cat "$DEV_PID") is gone or is not the DEV server; stopped nothing"
    fi
    rm -f "$DEV_PID"
    ;;
  status)
    echo "== PROD (your everyday Rex; this script never changes it)"
    rex --autostart=false server status 2>&1 | grep -E '^(listener|pid|instance|version):' | sed 's/^/   /' \
      || echo "   (not running)"
    echo "   config: $PROD_CONFIG"
    if grep -qxF -- '-- >>> rex-files-sidecar >>>' "$PROD_CONFIG" 2>/dev/null; then
      echo "   rex-files-sidecar: installed"
    else
      echo "   rex-files-sidecar: not installed"
    fi
    echo "== DEV (development)"
    if dev_alive; then
      rex -S "$DEV_URL" --autostart=false server status 2>&1 | grep -E '^(listener|pid|instance)' | sed 's/^/   /'
      echo "   config: $DEV_CONFIG"
      echo "   sessions: $(dev_rex ls --json | jq '.sessions | length')"
    else
      echo "   (not running; start it with scripts/dev.sh up)"
    fi
    ;;
  check)
    REX_CONFIG="$DEV_CONFIG" rex config check
    ;;
  reload)
    dev_rex config reload
    ;;
  rex)
    dev_rex "$@"
    ;;
  *)
    say "unknown command: $cmd (up / down / status / check / reload / rex ...)"
    exit 2
    ;;
esac
