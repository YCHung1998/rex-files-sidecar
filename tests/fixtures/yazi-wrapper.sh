#!/bin/bash
# Test fixture: a yazi wrapper that does not exec (like yazi's cwd-on-quit recipe), so the
# program Rex reports for the sidebar is bash, not yazi. Used by dev/init.lua and tests/smoke.sh.
yazi "$@"
