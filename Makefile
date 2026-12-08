# make test          all tests: install/uninstall checks, then end-to-end checks on a DEV Rex server
# make test-install  install.sh/uninstall.sh on a throwaway config (no Rex server needed)
# make test-smoke    starts the DEV server, runs tests/smoke.sh, stops the DEV server
.PHONY: test test-install test-smoke

test: test-install test-smoke

test-install:
	tests/install.test.sh

# Stops the DEV server afterwards only if it wasn't already running.
test-smoke:
	@if [ -f .dev/server.pid ] && scripts/dev.sh rex ls >/dev/null 2>&1; then started=0; else started=1; scripts/dev.sh up || exit 1; fi; \
	tests/smoke.sh; status=$$?; [ "$$started" = 0 ] || scripts/dev.sh down; exit $$status
