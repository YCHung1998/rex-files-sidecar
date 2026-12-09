#!/bin/bash
# Safety test: if a temp folder can't be made (TMPDIR missing, disk full), no script may delete
# anything but its own temp folder. Each test script, and install.sh/uninstall.sh, is run in a
# throwaway copy of this checkout with TMPDIR pointing nowhere; the copy must still be there after.
#
#   tests/tmpdir-safety.test.sh        # exit 0 when every check passes
set -u
unset CDPATH

ROOT=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '  \033[32mPASS\033[0m %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf '  \033[31mFAIL\033[0m %s\n' "$*"; }

base=$(mktemp -d "${TMPDIR:-/tmp}/rfs-safety.XXXXXX") || { echo "can't make a temp folder"; exit 2; }
base=$(cd "$base" && pwd -P) || exit 2
[ -n "$base" ] && [ "$base" != / ] || exit 2
trap 'rm -rf "$base"' EXIT
mkdir -p "$base/bin" "$base/state"
printf '#!/bin/sh\nexit 1\n' >"$base/bin/rex"; chmod +x "$base/bin/rex"   # no real Rex is ever reached

for script in tests/install.test.sh tests/smoke.sh tests/restore.test.sh tests/export.test.sh \
              scripts/install.sh scripts/uninstall.sh; do
  [ -f "$ROOT/$script" ] || continue
  copy="$base/copy-$(basename "$script")"
  mkdir -p "$copy" && (cd "$ROOT" && tar cf - --exclude .git --exclude .dev --exclude dist .) | (cd "$copy" && tar xf -)
  touch "$copy/.canary"
  args=(); case "$script" in scripts/*) args=(--config "$base/cfg/init.lua" --no-reload) ;; esac
  (cd "$copy" && PATH="$base/bin:$PATH" TMPDIR="$base/does-not-exist/" XDG_STATE_HOME="$base/state" \
    exec bash "$script" ${args[@]+"${args[@]}"} >/dev/null 2>&1) &
  pid=$!
  for _ in $(seq 100); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null; bad "$script: still running after 10 seconds"; fi
  wait "$pid" 2>/dev/null
  if [ -f "$copy/.canary" ] && [ -f "$copy/$script" ]; then ok "$script: the checkout is untouched"
  else bad "$script: the checkout was deleted"; fi
done

# Scripts that stop early above (no DEV server, a long path) are safe by luck; check the code too.
while IFS= read -r line; do
  bad "unchecked mktemp: $line"
done < <(cd "$ROOT" && grep -nE 'mktemp -d' scripts/*.sh tests/*.sh | grep -v '||' | grep -v '^tests/tmpdir-safety.test.sh:')
[ "$fail" -gt 0 ] || ok "every mktemp -d in scripts/ and tests/ handles failure (||)"

echo
echo "Result: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
