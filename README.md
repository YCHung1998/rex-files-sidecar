# rex-files-sidecar

A file sidebar for the [Rex](https://www.superlogical.com/rex) terminal: press **`ctrl+b` then `e`**
and a [yazi](https://yazi-rs.github.io) file manager opens on the right of the tab, in the
directory you are working in. Press it again to close it.

> Unofficial: not made by, endorsed by, or affiliated with Superlogical, the maker of Rex.

[中文說明](README.zh-TW.md) · [For AI coding agents](AGENTS.md)

```
┌──────────────────────────────────────┬────────────────────┐
│ ~/project $ git status               │ ~/project          │
│ On branch main                       │   docs/            │
│ nothing to commit                    │   src/             │
│ ~/project $ █                        │   tests/           │
│                                      │   README.md        │
│                                      │   package.json     │
│            your panes (70%)          │  yazi sidebar (30%)│
└──────────────────────────────────────┴────────────────────┘
```

- **One key, toggles.** Opens if the tab has no sidebar, closes it if it has one, from any pane,
  including the sidebar itself.
- **Starts where you are.** yazi opens in the directory of the pane you pressed the key in.
- **Full height.** The sidebar sits on the right of the whole tab, even when the tab is already
  split into several panes.
- **One per tab.** Each tab has its own sidebar; pressing the key fast never opens two.
- **Careful install.** `--dry-run` shows every change first. Everything is checked in a private
  temp folder before anything is written; then one marked block goes into your Rex config, after a
  backup. `uninstall.sh` restores the config byte for byte (if the file didn't end with a newline,
  one is added).

## Requirements

| | Version tested | Notes |
|---|---|---|
| Rex | 1.0.1 (API revision 31) | needs `rex` on your PATH |
| yazi | 26.5.6 | without it, the sidebar tells you how to install it |
| macOS | yes | Linux has not been tested yet |
| bash, awk, jq | system versions | `jq` is only needed for the tests |

## Install

```sh
git clone https://github.com/YCHung1998/rex-files-sidecar.git rex-files-sidecar
cd rex-files-sidecar
scripts/install.sh --dry-run    # see exactly what would change; changes nothing
scripts/install.sh              # install and reload Rex
```

Then press `ctrl+b`, let go, and press `e`. You can also run **Files: Toggle Sidebar** from Rex's
command palette.

Options:

| Option | What it does |
|---|---|
| `--config PATH` | change another config file (default `$REX_CONFIG`, else `~/.config/rex/init.lua`) |
| `--no-reload` | don't run `rex config reload` at the end |
| `--dry-run` | print the change and stop |
| `--replace-block` | overwrite the block even if it was edited by hand (or written by a newer version) |

The key is `ctrl+b>e` unless you choose another in a settings line (see [Settings](#settings)).

Run `scripts/install.sh` again at any time to update. It rewrites its own block in place (the
block's text is always the same), never touches your settings line, and never adds a second
block. A block written by an earlier release is upgraded (see [Compatibility](#compatibility)). If
the block was edited by hand, or written by a newer version, it stops and changes nothing (exit 1,
also with `--dry-run`). Look at `--dry-run --replace-block`, move any settings you want to keep
into a settings line yourself, then run with `--replace-block`.

Exit status: `0` done; `1` failed, your config and the plugin were not changed; `2` bad usage; `3` installed, but
`rex config reload` failed (run it yourself); `4` a write failed partway, and the message names
the backup to copy back. Both scripts refuse to run as root, and refuse a config with Windows line
endings or damaged `rex-files-sidecar` markers.

### About `ctrl+b`

Binding `ctrl+b>e` makes `ctrl+b` the start of a key sequence, so `ctrl+b` on its own no longer
reaches the shell (where it moves the cursor back one character). If your config doesn't already
handle that, `install.sh` prints the one line that keeps it working, pressing `ctrl+b` twice:

```lua
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })
```

Or pick a key without a prefix: `rex_files_sidecar = { key = "cmd+shift+e" }` above the block.

## Uninstall

```sh
scripts/uninstall.sh --dry-run
scripts/uninstall.sh
```

It backs your config up, deletes the plugin file it installed (and its folders if they are then
empty; anything else you put there is kept), removes the block, and reloads Rex if it is running.
Your `rex_files_sidecar = { ... }` settings line, if any, is kept. A config left with nothing in it
is deleted (if it is a symlink, the file it points to is emptied instead).

## What install changes

Two things, plus a backup and the folders they need:

1. Copies `plugin/init.lua` to `~/.config/rex/plugins/rex-files-sidecar/init.lua`.
2. Appends this block to `~/.config/rex/init.lua` (or rewrites it in place, if it is already there):

   ```lua
   -- >>> rex-files-sidecar >>>
   -- Managed by rex-files-sidecar (scripts/install.sh); scripts/uninstall.sh removes it.
   -- Settings go in a rex_files_sidecar = { ... } line above this block, not in it.
   -- A broken plugin only logs a warning here; the rest of this file still loads.
   do
     local ok, err = pcall(function()
       dofile("/absolute/path/to/.config/rex/plugins/rex-files-sidecar/init.lua").setup(rex_files_sidecar or { key = "ctrl+b>e" })
     end)
     if not ok then rex.log("warn", "rex-files-sidecar: " .. tostring(err)) end
   end
   -- <<< rex-files-sidecar <<<
   ```

3. Backup: `~/.local/state/rex-files-sidecar/backups/init.lua.<date>-<time>.<random>` (under
   `$XDG_STATE_HOME` if set). Backups are kept outside the config folder, so they never end up in
   a dotfiles repository. They are full copies of your config; delete old ones when you no longer
   need them.

Before writing anything, it runs `rex config check`, in a private temp folder, on your config as
it is and on your config with the block (loading the plugin without `pcall`, so errors show); the
second must register exactly one more action. If any of that fails, nothing is written. (These
checks run your config's Lua, as Rex itself does.) The installed copy is separate from
your checkout, so editing the source doesn't change your running Rex until you install again.

## Settings

Put your settings on their own line **above** the block, in your config:

```lua
rex_files_sidecar = { key = "ctrl+b>e", ratio = 0.6, yazi = "/opt/homebrew/bin/yazi" }
```

When this table exists, the plugin uses it instead of the defaults in the block (so include `key`
if you want one). `install.sh` and `uninstall.sh` never change lines outside their block, so your
settings survive updates. Don't edit the block itself. Unknown or invalid fields are ignored with
a warning in Rex's log (see [Compatibility](#compatibility)). Fields:

| Field | Default | Meaning |
|---|---|---|
| `key` | none | key to bind, such as `"ctrl+b>e"` |
| `ratio` | `0.7` | share of the width your panes keep; the sidebar gets the rest |
| `yazi` | `"yazi"` | the yazi program, found on your shell's `PATH`, or an absolute path |
| `path` | none | directories to put in front of `PATH` for the sidebar, e.g. `{ "/opt/homebrew/bin" }` |
| `name` | `"files_toggle"` | action name, for a second sidebar setup with its own key (`a-z 0-9 _`) |
| `label` | `rex-files-sidecar` (`rex-files-sidecar.<name>` with a `name`; `-dev` on the DEV server) | pane label; must start with `rex-files-sidecar` |

## Develop

Changes are made and tested against a **second, separate Rex server**, so your everyday Rex is
never touched while you work:

```sh
make test                 # everything below in one go (starts and stops DEV itself)
scripts/dev.sh up         # start the DEV server (its own socket, config and state in this folder)
scripts/dev.sh status     # your PROD Rex and the DEV one, side by side
# edit plugin/init.lua, then:
scripts/dev.sh reload
tests/smoke.sh            # end-to-end checks on DEV, ending with "PROD was not touched"
tests/install.test.sh     # checks of install.sh/uninstall.sh on a throwaway config
scripts/dev.sh down
scripts/install.sh        # when you are happy, put the new version into your real Rex
```

The DEV server is not shown in the Rex app; drive it with `scripts/dev.sh rex ...` and look at
a pane with `scripts/dev.sh rex capture -s <session> -b <block> --trim`.

## How it works

The plugin defines one action. When it runs, it lists the blocks in the session, looks for a pane
labelled `rex-files-sidecar` in the same tab, and closes it with the `block.close` API if there is one.
Otherwise it asks the focused pane for its directory, finds the tab's outermost split with
`session.view`, and adds a shell pane after it with `ratio = 0.7` that runs yazi. The label is its
only state, so it behaves the same after Rex reloads its config or restarts (a sidebar Rex restores
after a restart comes back as a plain shell, and the key still closes it).

## Security

- **Check what you install.** `install.sh` runs this checkout's Lua through `rex config check`
  and then loads it into Rex on every start, with your user's permissions. Clone from the
  project's own page (https://github.com/YCHung1998/rex-files-sidecar) and compare `git rev-parse HEAD` with the commit or release shown there.
  Read `plugin/init.lua` (about 250 lines) if you are unsure.
- **Nothing runs as root, nothing leaves your machine.** The scripts refuse root, make no
  network calls, and the plugin only calls Rex's own API.
- **The sidebar is yazi.** yazi's previewers and openers run programs on the files you browse;
  that is yazi's behavior, configured in your yazi settings.
- **Closing is by label.** Pressing the key closes the panes in the tab labelled
  `rex-files-sidecar` (or `rex-files-sidecar.<name>` for a setup with its own `name`), and ends
  what runs in them. A label must start with `rex-files-sidecar`, so it never matches Rex's own
  labels such as `shell`. A pane that gets that label some other way (you set it, or a split copies
  it) would be closed too: the CLI's `rex split` does not copy labels; whether a split in the Rex
  app does has not been checked.
- Report a vulnerability privately through the repository's "Report a vulnerability" button
  (GitHub private vulnerability reporting), not in a public issue.

## Compatibility

What stays stable, so an update never surprises you:

- **Your settings line keeps working.** `rex_files_sidecar = { ... }` is read by every version.
  A setting a version doesn't know (for example one meant for a newer version) is ignored with a
  warning in Rex's log. A setting of the wrong type, or with a value that breaks a rule Rex 1.0.1
  is known to apply, or that keeps the sidebar safe to close (`name`: `a-z 0-9 _`, other characters
  become `_`, never ending up as another setup's `files_toggle`; `label`: must start with `rex-files-sidecar`, then `A-Z a-z 0-9 - _ .`, up to 64;
  `path`: a non-empty list), falls back to its default. None of this stops the plugin from loading.
  What Rex checks itself: the key (one it doesn't understand is a config error that
  `rex config check` reports; install.sh runs that check before writing), and any rule a newer Rex
  adds (pressing the key then shows Rex's error). If a setting is ever renamed, the old name keeps
  working.
- **Updates recognise older installs.** The block carries a format number
  (`-- rex-files-sidecar block format: N`). `install.sh` upgrades, without asking, a block that is
  exactly what an earlier release wrote (0.3.x onwards); it leaves alone a block you edited, and
  one written by a *newer* version (it says so, and doesn't call it "edited by hand").
- **Any version can uninstall any other.** The two marker lines
  `-- >>> rex-files-sidecar >>>` / `-- <<< rex-files-sidecar <<<`, the plugin path
  `<config dir>/plugins/rex-files-sidecar/init.lua`, the settings name `rex_files_sidecar`, and
  the action name `files_toggle` will not change without a new major version.
- **Rex versions.** Tested with Rex 1.0.1 (API revision 31). `install.sh` prints a note when your
  Rex reports another revision; it still installs. If a Rex API the plugin uses is missing or
  fails, the plugin falls back (for example, splitting the current pane instead of the whole tab)
  or says what to do, instead of breaking.
- **Version numbers** follow semantic versioning: a patch fixes bugs, a minor version adds
  things without breaking the above, a major version is the only place any of it can change (and
  its CHANGELOG entry says how to move).

`tests/fixtures/` holds configs written by released versions; every test run checks that the
current version upgrades and uninstalls them.

## Limitations

- Only tested on macOS with Rex 1.0.1. The Rex behavior this relies on was observed, not taken
  from a published API reference, and may change in later versions.
- Sessions on remote hosts (`rex -S`) have not been tested.
- yazi's three columns are cramped at 30% width.
- The DEV server is not visible in the Rex app.

## License

MIT. See [LICENSE](LICENSE); third-party code is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
