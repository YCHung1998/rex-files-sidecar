# Shared by install.sh and uninstall.sh. Not meant to be run on its own.
#
# Both scripts work the same way: compute every new file in a private temp folder, check it
# there, and only then write. Nothing is written to the config folder except the config itself
# and the plugin file.

unset CDPATH   # with CDPATH set, cd prints the folder and breaks $(cd ... && pwd)
ROOT=$(cd "$(dirname "$0")/.." && pwd)
START_MARK='-- >>> rex-files-sidecar >>>'
END_MARK='-- <<< rex-files-sidecar <<<'
BACKUP_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/rex-files-sidecar/backups"

say()  { printf '%s\n' "$*" >&2; }
die()  { say "rex-files-sidecar: $*"; exit 1; }

default_config() {
  printf '%s\n' "${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}"
}

# Absolute, clean path without creating anything (a dry run must not touch the disk), resolved
# the way the system will resolve it: the nearest existing folder through cd + pwd -P (symlinks
# and ".." as the kernel sees them), then ".", "..", and "//" folded in the part that doesn't
# exist yet. So the same config always gets the same path, before and after its folder exists.
# Runs in a subshell with globbing off, so * ? [ in a new folder name stay literal.
# Callers run lua_safe on the raw path first (this function would drop trailing newlines).
abspath() (
  set -f
  p=$1; rest=""
  case "$p" in /*) ;; *) here=$(pwd -P) || { say "rex-files-sidecar: the current folder no longer exists; use an absolute --config path"; exit 1; }; p="$here/$p" ;; esac
  head=$p
  while [ ! -d "$head" ]; do
    rest="${head##*/}${rest:+/$rest}"
    head=${head%/*}; head=${head:-/}
  done
  out=$(cd -P "$head" 2>/dev/null && pwd -P) || { say "rex-files-sidecar: can't enter $head"; exit 1; }
  first=${rest%%/*}
  if [ "$first" != "$rest" ] && [ -e "$out/$first" ] && [ ! -d "$out/$first" ]; then
    say "rex-files-sidecar: $out/$first is a file, not a folder"; exit 1
  fi
  IFS=/
  for part in $rest; do
    case "$part" in
      ""|.) ;;
      ..) out=$(dirname "$out") ;;
      *) out="${out%/}/$part" ;;
    esac
  done
  printf '%s\n' "$out"
)

plugin_dir_for() { printf '%s/plugins/rex-files-sidecar\n' "$(dirname "$1")"; }

not_root() {
  [ "$(id -u)" != 0 ] || die "don't run this as root (or with sudo); it changes your own Rex config"
}

# The path ends up inside a Lua string literal, dofile("..."): refuse anything that could break
# out of it or be read as an escape sequence.
lua_safe() {
  case "$1" in
    *\"*|*\\*|*[[:cntrl:]]*)
      die "this path can't be written into a Lua string safely (it has \", \\ or a control character): $(printf '%q' "$1")" ;;
  esac
}

# Refuses a config we could misread: CRLF line endings, or markers that are not
# start, end, start, end... in order. So removing a block can never eat the rest of the file.
check_config() {
  local cfg=$1
  [ -f "$cfg" ] || return 0
  if LC_ALL=C grep -q $'\r' "$cfg"; then
    die "$cfg has Windows (CRLF) line endings; convert it to LF first"
  fi
  awk -v S="$START_MARK" -v E="$END_MARK" '
    $0 == S { if (open || seen) { bad = NR; exit } open = 1; seen = 1 }
    $0 == E { if (!open) { bad = NR; exit } open = 0 }
    END { if (bad || open) exit 1 }
  ' "$cfg" || die "$cfg has rex-files-sidecar markers out of order, nested, unclosed, or more than one block; fix them by hand first"
}

# The config without our block, and without the one blank line install put before it.
# A config that doesn't exist prints nothing.
strip_block() {
  [ -f "$1" ] || return 0
  awk -v S="$START_MARK" -v E="$END_MARK" '
    inblk { if ($0 == E) inblk = 0; next }
    $0 == S { inblk = 1; held = 0; next }
    { if (held) print ""; held = 0 }
    $0 == "" { held = 1; next }
    { print }
    END { if (held) print "" }
  ' "$1"
}

has_block() { [ -f "$1" ] && grep -qxF -- "$START_MARK" "$1"; }

# The config with our block replaced in place by the file $2, or $2 appended after a blank line.
# (The block file's path goes through the environment: awk -v would read backslashes as escapes.)
with_block() {
  local cfg=$1 block=$2
  if has_block "$cfg"; then
    B="$block" awk -v S="$START_MARK" -v E="$END_MARK" '
      inblk { if ($0 == E) inblk = 0; next }
      $0 == S {
        while ((r = (getline line < ENVIRON["B"])) > 0) print line
        if (r < 0) exit 3
        close(ENVIRON["B"]); inblk = 1; next
      }
      { print }
    ' "$cfg"
  else
    strip_block "$cfg" || return 1
    if [ -f "$cfg" ] && [ -s "$cfg" ]; then printf '\n'; fi
    cat "$block"
  fi
}

# The block as it is in the config now (markers included).
current_block() {
  awk -v S="$START_MARK" -v E="$END_MARK" '$0 == S { on = 1 } on { print } $0 == E { on = 0 }' "$1"
}

# The block format number in the config's block (the "-- rex-files-sidecar block format: N" line);
# 1 for a block without one (0.3.x).
block_format() {
  local n
  n=$(current_block "$1" | sed -n 's/^-- rex-files-sidecar block format: \([0-9][0-9]*\)$/\1/p' | head -1)
  printf '%s\n' "${n:-1}"
}

# num_gt A B: whether the number A is greater than B, for digit strings of any length (no shell
# arithmetic, which fails on numbers too big for it).
num_gt() {
  local a=${1#"${1%%[!0]*}"} b=${2#"${2%%[!0]*}"}   # drop leading zeros
  [ ${#a} -gt ${#b} ] || { [ ${#a} -eq ${#b} ] && [[ "$a" > "$b" ]]; }
}

# Whether block format $1 is newer than this version's.
format_newer() { num_gt "$1" "$BLOCK_FORMAT"; }

# The exact block rex-files-sidecar 0.3.x wrote, so later versions recognise it as untouched and
# upgrade it. Never change this text: tests/fixtures/written-by-0.3.0.lua was written by 0.3.0.
render_block_0_3() {
  printf '%s\n' "$START_MARK" \
    "-- Managed by rex-files-sidecar (scripts/install.sh); scripts/uninstall.sh removes it." \
    "-- Settings go in a rex_files_sidecar = { ... } line above this block, not in it." \
    "-- A broken plugin only logs a warning here; the rest of this file still loads." \
    "do" \
    "  local ok, err = pcall(function()" \
    "    dofile(\"$1\").setup(rex_files_sidecar or { key = \"ctrl+b>e\" })" \
    "  end)" \
    "  if not ok then rex.log(\"warn\", \"rex-files-sidecar: \" .. tostring(err)) end" \
    "end" \
    "$END_MARK"
}

# Whether the config appears to set its own rex_files_sidecar = { ... } settings (used for messages only).
has_settings() { [ -f "$1" ] && grep -qE '^[[:space:]]*(local[[:space:]]+)?rex_files_sidecar[[:space:]]*=' "$1"; }

# Refuses targets we can't write as a plain file, before anything is written.
check_targets() {
  local cfg=$1 dst=$2
  if [ -L "$cfg" ] && [ ! -e "$cfg" ]; then die "$cfg is a symlink to something that doesn't exist; create it first"; fi
  if [ -e "$cfg" ] && [ ! -f "$cfg" ]; then die "$cfg is not a regular file"; fi
  if [ -L "$dst" ] || { [ -e "$dst" ] && [ ! -f "$dst" ]; }; then
    die "$dst is a symlink or not a regular file; remove it first"
  fi
}

# Whether a backup could be written, checked before anything is written.
backup_possible() {
  if [ -L "$BACKUP_DIR" ]; then die "$BACKUP_DIR is a symlink; refusing to put a copy of your config there"; fi
  writable "$BACKUP_DIR" || die "can't write backups to $BACKUP_DIR; nothing was changed"
}

# Can we write this file (or create it, and the folders above it)?
writable() {
  local p=$1
  if [ -e "$p" ]; then [ -w "$p" ]; return; fi
  while [ ! -e "$p" ]; do p=$(dirname "$p"); done
  [ -d "$p" ] && [ -w "$p" ]
}

need_rex() { command -v rex >/dev/null 2>&1 || die "the rex command was not found on PATH"; }

# rex config check on a file; prints its output, or shows it and fails.
config_check() {
  local out
  if ! out=$(REX_CONFIG="$1" rex config check 2>&1); then
    say "$out"
    return 1
  fi
  printf '%s\n' "$out"
}

count_of() { sed -n "s/^$1: //p" | head -1; }

# Copies the config to a new, never-reused file in the private backup folder; prints its path.
backup() {
  local cfg=$1 bak
  (umask 077 && mkdir -p "$BACKUP_DIR") || die "couldn't create $BACKUP_DIR; nothing was changed"
  bak=$(umask 077 && mktemp "$BACKUP_DIR/$(basename "$cfg").$(date +%Y%m%d-%H%M%S).XXXXXX") \
    || die "couldn't create a backup in $BACKUP_DIR; nothing was changed"
  cat "$cfg" >"$bak" || die "couldn't write the backup $bak; nothing was changed"
  printf '%s\n' "$bak"
}

# Whether a run would reload Rex, and why not.
reload_plan() {
  local cfg=$1 explicit=$2 no_reload=$3
  if [ "$no_reload" = 1 ]; then echo "skip: --no-reload"; return; fi
  if [ "$explicit" = 1 ] && [ "$cfg" != "$(abspath "$(default_config)")" ]; then
    echo "skip: $cfg is not the config your Rex server reads"; return
  fi
  echo "reload"
}

say_plan_reload() {
  local plan
  plan=$(reload_plan "$@")
  if [ "$plan" = reload ]; then say "  reload    rex config reload (only if Rex is already running; never starts it)"
  else say "  no reload (${plan#skip: })"; fi
}

# Reloads Rex, never starting a server that isn't running. Exit 3 if the reload failed.
reload_if_live() {
  local plan
  plan=$(reload_plan "$@")
  if [ "$plan" != reload ]; then say "not reloaded (${plan#skip: })"; return 0; fi
  if rex --autostart=false config reload >/dev/null 2>&1; then
    say "reloaded:  rex config reload"
  else
    say "rex-files-sidecar: the change is in place, but 'rex config reload' failed (is Rex running?)."
    say "Run 'rex config reload' yourself, or restart Rex."
    exit 3
  fi
}

# A key like ctrl+b>e makes ctrl+b start a sequence, so ctrl+b alone stops reaching the terminal
# (shells use it to move the cursor back). Say how to keep it, unless the config already does.
#   prefix_note <key> <config path to show> <file to look in>
prefix_note() {
  local key=$1 cfg=$2 content=$3 prefix
  case "$key" in *">"*) ;; *) return 0 ;; esac
  prefix=${key%%>*}
  if [ -f "$content" ] && grep -qF "rex.bind(\"$prefix>$prefix\"" "$content"; then return 0; fi
  say ""
  say "note: binding $key makes $prefix start a key sequence, so $prefix on its own no longer"
  say "      reaches programs in the terminal. To keep it (press $prefix twice), add this to $cfg:"
  say "        rex.bind(\"$prefix>$prefix\", \"pane.send_key\", { key = \"$prefix\" })"
}

# The write step failed after something was already changed: say exactly how to recover.
write_failed() {
  local what=$1 bak=$2
  say "rex-files-sidecar: couldn't write $what. The change may be partly done."
  say "Your config as it was before is in $bak; copy it back if needed."
  exit 4
}
