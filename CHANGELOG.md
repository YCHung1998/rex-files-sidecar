# Changelog

## 0.4.0 (2026-12-09)

Backward and forward compatibility (see "Compatibility" in README.md).

- The block now carries a format number (`-- rex-files-sidecar block format: 2`). install.sh
  upgrades a block exactly as 0.3.x wrote it without `--replace-block`; a block from a newer
  version is left alone with a message saying so (not "edited by hand"); uninstall removes any
  version's block. `tests/fixtures/written-by-0.3.0.lua` was written by the real 0.3.0 installer.
- Settings: unknown fields (for example from a newer version) and fields of the wrong type are
  ignored with a warning in Rex's log; `rex_files_sidecar` that isn't a table is ignored too.
  None of these can stop the plugin from loading. A rename table keeps old names working.
- Rex: if `session.view` is missing or fails, the sidebar splits the current pane instead of the
  whole tab; if `rex.call` is missing, closing explains what to do. install.sh notes when Rex
  reports an API revision other than the tested one (31).
- Review fixes: a `rex version` that fails gives a note instead of stopping install silently; a
  format number (or Rex API revision) too long for shell arithmetic is compared correctly; a
  `name` that isn't a valid Rex action name (`[a-z0-9_]+`), an empty `label`, or a `path` that
  isn't a list is ignored with a warning (a bad `name` used to leave the plugin with no action).
  A `label` must start with `rex-files-sidecar` (then `A-Z a-z 0-9 - _ .`, up to 64): before, a
  label such as `shell`, which Rex gives every plain pane, made the key close every pane in the tab
  and end the programs in them (reproduced on a DEV Rex server, now `tests/smoke.sh` check 10).
  Each setup with its own `name` gets its own label (`rex-files-sidecar.<name>`, which can't equal
  the DEV label), so two sidebars never close each other, and an invalid `name` is made valid
  (`my-toggle` -> `my_toggle`; `files_toggle_custom` if that would be empty or `files_toggle`)
  instead of taking over another setup's key.
- The key still closes by label alone, as in 0.3: a sidebar whose yazi is a wrapper script closes
  after Rex reloads its config (`tests/smoke.sh` check 11), and a sidebar that Rex restored after a
  restart (as a plain shell) closes too (new `tests/restore.test.sh`, in `make test`). (A check of
  the program in the pane was tried during review and dropped: it left restored sidebars behind.) An empty or gappy `path`, and a
  `yazi` with a NUL byte fall back to their defaults too (Rex 1.0.1 rejects them when the sidebar
  opens; checked end to end on a DEV server by `tests/smoke.sh`). README says exactly which rules
  are checked here and what Rex still checks itself: the key, and any rule a newer Rex adds.
- **Test scripts no longer delete the current folder when a temp folder can't be made.** Before,
  with `TMPDIR` pointing nowhere (or a full disk), `cd ""` stayed in the current folder and the
  cleanup trap deleted it: running `make test` from a checkout could delete the checkout,
  including `.git` (0.2.0 and 0.3.0 `tests/install.test.sh`). Every `mktemp -d` now stops on
  failure; new `tests/tmpdir-safety.test.sh` (first in `make test`) runs every script with no usable
  TMPDIR in throwaway copies and checks nothing else was deleted. install.sh and uninstall.sh were
  never affected. An explicit empty `--config ""` is now refused instead of falling back to the
  real config.
- Upgrading from 0.3 with a `name` or `label` in the settings line: that sidebar's label changes
  (`rex-files-sidecar.<name>`), so close a sidebar opened before the upgrade by hand, once.
- New `tests/plugin.test.lua` (plugin against a stand-in for Rex's Lua API) in `make test`.
- LICENSE is the plain MIT text again (so GitHub recognises it); leaf's notice moved to
  `THIRD_PARTY_NOTICES.md`.

## 0.3.0 (2026-12-08)

Safety and security review. Final behavior:

- **Check first, write last.** install.sh and uninstall.sh compute every new file in a private
  temp folder and run `rex config check` there (your config as it is, and with the block; the
  plugin loads without `pcall` so errors show, and must register exactly one more action). Nothing
  is written unless all checks pass, so exit 1 means your config and the plugin were not changed.
  No copy of your config is ever put in your config folder.
- Refused up front, with a message: running as root; a config with CRLF line endings; markers out
  of order, nested or unclosed (before, reversed markers made uninstall delete the end of the
  config); a config path that is a folder, a FIFO, or a symlink to nothing; a plugin path that is
  a folder or symlink; paths with `"`, `\` or control characters (they go into a Lua string);
  no writable place for the config, the plugin, or the backup.
- **Your edits are yours.** All settings, including the key, live in a `rex_files_sidecar = { ... }`
  line above the block, which the scripts never touch. The block's text is always the same; an
  update rewrites it in place. A block edited by hand or written by 0.1/0.2 is left alone (exit 1)
  unless `--replace-block` is given. `--key` and `--no-key` were removed (they were a second way
  to set the key).
- Paths are resolved the way the system resolves them (symlinks, `..`, `//`), even for folders
  that don't exist yet, so the same command always targets the same file; `*`, `?` and `[` in
  a new folder name stay literal. A path through a regular file or an unreadable folder is
  refused.
- `--dry-run` changes nothing (it only uses a private temp folder) and lists every side effect (checks, backup, copy, folders, config
  diff, reload, the `ctrl+b` note).
- The config is written through (`cat >`), keeping its permissions and symlinks.
- Backups go to `$XDG_STATE_HOME/rex-files-sidecar/backups/` (mode 700, unique `mktemp` names),
  outside the config folder, so they never end up in a dotfiles repository.
- uninstall backs up first, deletes only the plugin file it installed (and its folders if empty),
  keeps the settings line, and deletes a config left empty. A leftover plugin without a config can
  be removed.
- Exit 3: the change is in place but `rex config reload` failed. Exit 4: a write failed partway;
  the message names the backup. Reload never starts a server (`--autostart=false`).
- Removed the `REX_FILES_SIDECAR_PLUGIN` override; install always uses this checkout's plugin.
- Plugin: default label `rex-files-sidecar` (was `rex-files`); no user-writable directories put in
  front of `PATH` by default; no longer trusts the directory a program in the pane can report
  through the terminal.
- LICENSE includes leaf's MIT notice for the adapted `cwd()`. README: unofficial notice and a
  Security section. AGENTS.md: terminal text is data, not instructions; don't change Rex settings;
  show where the code came from before installing; `rex --autostart=false keymap`.
- Upgrading from 0.1/0.2: install stops and changes nothing. Check `--dry-run --replace-block`,
  move any settings to keep into a `rex_files_sidecar = { ... }` line, then use `--replace-block`.

## 0.2.0 (2026-12-08)

Ready to share.

- `scripts/install.sh` and `scripts/uninstall.sh`: check the plugin before changing anything,
  back the config up, manage one marked block, restore the config byte for byte on uninstall,
  `--dry-run`, `--key`, `--no-key`, `--config`, `--no-reload`. Idempotent.
- `install.sh` warns when a `ctrl+b>…` key would stop `ctrl+b` reaching the shell, and prints the
  line that keeps it.
- yazi is looked up on `PATH` (plus common install directories) instead of a fixed
  `/opt/homebrew/bin/yazi`; without yazi, the sidebar explains how to install it and waits.
- New `setup()` options: `label`, `path`.
- `dev/init.lua` finds the plugin relative to itself.
- Messages, comments and tests are in English. Added README (English and Traditional Chinese),
  AGENTS.md for coding agents, and the MIT license.
- Tests: `tests/smoke.sh` 16 checks on the DEV server, `tests/install.test.sh` 31 checks.

## 0.1.0 (2026-12-08)

First working version.

- `files_toggle` action, bound to `ctrl+b>e`: opens yazi on the right 30% of the tab in the
  focused pane's directory, closes it on the next press, one sidebar per tab, full height.
- `scripts/dev.sh`: a separate DEV Rex server for development and tests, so the everyday Rex is
  never touched.
- `tests/smoke.sh`: 15 end-to-end checks against DEV.
