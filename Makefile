# make test          all tests: plugin unit tests, install/uninstall checks, then end-to-end checks on a DEV Rex server
# make test-plugin   plugin/init.lua against a stand-in for Rex's Lua API (needs `lua`; skipped without it)
# make test-install  install.sh/uninstall.sh on a throwaway config (no Rex server needed)
# make test-smoke    starts the DEV server, runs tests/smoke.sh, stops the DEV server
# make test-restore  restarts a temporary Rex server with restored sessions (tests/restore.test.sh)
# make test-safety   runs every script with no usable TMPDIR, in copies: nothing else may be deleted
.PHONY: test test-safety test-plugin test-install test-smoke test-restore

test: test-safety test-plugin test-install test-smoke test-restore

test-plugin:
	@if command -v lua >/dev/null 2>&1; then lua tests/plugin.test.lua; \
	else echo "skipped tests/plugin.test.lua: lua is not installed (brew install lua)"; fi

test-install:
	tests/install.test.sh

# Stops the DEV server afterwards only if it wasn't already running.
test-smoke:
	@if [ -f .dev/server.pid ] && scripts/dev.sh rex ls >/dev/null 2>&1; then started=0; else started=1; scripts/dev.sh up || exit 1; fi; \
	tests/smoke.sh; status=$$?; [ "$$started" = 0 ] || scripts/dev.sh down; exit $$status

test-restore:
	tests/restore.test.sh

test-safety:
	tests/tmpdir-safety.test.sh
