-- Unit tests for plugin/init.lua, run with a stand-in for Rex's Lua API (no Rex needed):
--
--   lua tests/plugin.test.lua        # exit 0 when every check passes
--
-- Rex runs plugins in Lua 5.1 (gopher-lua); these tests run on any Lua from 5.1 on.
-- They cover settings compatibility (unknown or wrong settings never break loading) and
-- Rex compatibility (a missing or failing Rex API degrades with a clear message).

local here = (arg and arg[0] or "tests/plugin.test.lua"):match("^(.*)/[^/]*$") or "."
local PLUGIN = here .. "/../plugin/init.lua"

local pass, fail = 0, 0
local function check(desc, cond, detail)
  if cond then pass = pass + 1; print("  \27[32mPASS\27[0m " .. desc)
  else fail = fail + 1; print("  \27[31mFAIL\27[0m " .. desc .. (detail and ("  (" .. detail .. ")") or "")) end
end

-- A fake Rex. world.view = nil makes session.view fail; world.no_call removes rex.call.
local function fake_rex(world)
  world = world or {}
  local r = { logs = {}, actions = {}, binds = {}, calls = {} }
  local function record(m, a) r.calls[#r.calls + 1] = { m = m, a = a } end
  r.api = {
    -- Like Rex 1.0.1: an action name must match [a-z0-9_]+.
    action = function(spec)
      if type(spec.name) ~= "string" or not spec.name:match("^[a-z0-9_]+$") then
        error("rex.action: action name " .. tostring(spec.name) .. " must match [a-z0-9_]+")
      end
      r.actions[spec.name] = spec
    end,
    bind = function(k, name) r.binds[#r.binds + 1] = { k = k, name = name } end,
    log = function(level, msg) r.logs[#r.logs + 1] = level .. ": " .. tostring(msg) end,
    block = {
      -- world.children[block_id] = the program Rex started in that pane ("login" for a plain shell).
      call = function(_, method, args)
        if method == "process" then
          local child = world.children and world.children[args.block_id]
          return { foreground = { name = "zsh", cwd = "/tmp/proj" },
                   child = child and { name = child, argv0 = child } or nil }
        end
      end,
    },
    session = setmetatable({}, { __index = function(_, m)
      return function(a)
        record(m, a)
        if m == "list_blocks" then return { blocks = world.blocks or {} } end
        if m == "view" then
          if world.view == nil then error("session.view is not available") end
          return world.view
        end
        if m == "new_split" then
          -- Like Rex 1.0.1: path_prepend must be a JSON array (a non-empty 1..n list), a label at
          -- most 128 characters with no control characters, and no NUL in the command.
          local b = a.layout.block
          local pp = b.options.path_prepend
          if pp ~= nil then
            local n = 0
            for _ in pairs(pp) do n = n + 1 end
            if n == 0 or n ~= #pp then return nil, "path_prepend: cannot unmarshal object into []string" end
          end
          -- Rex counts characters (not bytes), rejects C0 and C1 control characters, and quietly
          -- trims spaces from the ends (so a label with spaces would never be found again).
          local chars = select(2, b.label:gsub("[^\128-\191]", ""))
          if chars > 128 then return nil, "label must be at most 128 characters" end
          if b.label:find("%c") or b.label:find("\194[\128-\159]") then return nil, "label contains control character" end
          b.label = b.label:match("^%s*(.-)%s*$")
          for _, w in ipairs(b.options.command) do
            if w:find("\0", 1, true) then return nil, "posix_spawn: invalid argument" end
          end
          world.opened = (world.opened or 0) + 1
          return { block_ids = { "new" .. world.opened } }, nil
        end
      end
    end }),
  }
  if not world.no_call then
    r.api.call = function(m, a) record(m, a); return {}, nil end
  end
  return r
end

local function load_plugin(world, opts)
  local r = fake_rex(world)
  rex = r.api
  local ok, err = pcall(function() dofile(PLUGIN).setup(opts) end)
  return r, ok, err
end

local function has_log(r, pattern)
  for _, l in ipairs(r.logs) do if l:find(pattern) then return true end end
  return false
end

local function last_call(r, m)
  for i = #r.calls, 1, -1 do if r.calls[i].m == m then return r.calls[i].a end end
end

local CTX = { session_id = "s1", block_id = "b1" }
local LEFT = { block_id = "b1", label = "shell", window_id = "w1" }
local ROOT_VIEW = { windows = { { window_id = "w1", layers = { { kind = "tiled", layout = { split = { split_id = "sp1" } } } } } } }

print("1. settings: the usual ones work")
local r, ok = load_plugin({}, { key = "ctrl+b>e", ratio = 0.6 })
check("loads", ok)
check("action registered", r.actions.files_toggle ~= nil)
check("key bound", r.binds[1] and r.binds[1].k == "ctrl+b>e")
check("no warnings", #r.logs == 0)

print("2. settings: an unknown setting (from a newer version) is ignored with a warning")
r, ok = load_plugin({}, { key = "ctrl+b>e", future_thing = true })
check("loads, key still bound", ok and r.binds[1] and r.binds[1].k == "ctrl+b>e")
check("warning names the setting", has_log(r, "future_thing"))

print("3. settings: wrong types never break loading")
r, ok = load_plugin({}, "oops")
check("a non-table: loads, action registered", ok and r.actions.files_toggle ~= nil)
check("a non-table: warning", has_log(r, "rex_files_sidecar"))
r, ok = load_plugin({}, { key = 42 })
check("key = 42: loads, nothing bound, warning", ok and #r.binds == 0 and has_log(r, "key"))
r, ok = load_plugin({ blocks = { LEFT }, view = ROOT_VIEW }, { ratio = 2 })
check("ratio = 2: loads with a warning", ok and has_log(r, "ratio"))
pcall(r.actions.files_toggle.run, CTX)
local split = last_call(r, "new_split")
check("ratio = 2: the default 0.7 is used", split and split.ratio == 0.7)
r, ok = load_plugin({}, { path = "not-a-list" })
check("path = string: loads with a warning", ok and has_log(r, "path"))

r, ok = load_plugin({}, { name = "", label = "" })
check("name = \"\": loads as files_toggle_custom (never taking over files_toggle), warning",
  ok and r.actions.files_toggle_custom ~= nil and r.actions.files_toggle == nil and has_log(r, "name"))
r, ok = load_plugin({}, { name = "my-toggle" })
check("name = \"my-toggle\" (not [a-z0-9_]+): registered as my_toggle (never taking over files_toggle), warning",
  ok and r.actions.my_toggle ~= nil and r.actions.files_toggle == nil and has_log(r, "name"))
local weird = setmetatable({}, { __tostring = function() error("boom") end })
r, ok = load_plugin({}, { [weird] = 1, key = "ctrl+b>e" })
check("a setting name that can't be printed: loads, key still bound", ok and r.binds[1] and r.binds[1].k == "ctrl+b>e")
local weird2 = setmetatable({}, { __tostring = function() return {} end })  -- Lua 5.1 allows this
r, ok = load_plugin({}, { [weird2] = 1, key = "ctrl+b>e" })
check("a setting name whose __tostring returns a table: loads", ok and r.actions.files_toggle ~= nil)
r, ok = load_plugin({}, { path = { foo = 1 } })
check("path = { foo = 1 } (not a list): loads with a warning", ok and has_log(r, "path"))

print("3b. settings: values Rex 1.0.1 rejects are caught here, so the sidebar still opens")
local function opens(opts, why)
  local rr, okk = load_plugin({ blocks = { LEFT }, view = ROOT_VIEW }, opts)
  local ran, err = pcall(rr.actions.files_toggle.run, CTX)
  check(why .. ": loads, warns, and the sidebar opens", okk and has_log(rr, next(opts)) and ran,
    not ran and tostring(err) or nil)
end
opens({ path = {} }, "path = {}")
opens({ path = { [1] = "/a", [3] = "/b" } }, "path with a gap")
opens({ path = { "/a\0b" } }, "path with a NUL")
opens({ label = string.rep("x", 129) }, "label of 129 characters")
opens({ label = "two\nlines" }, "label with a newline")
opens({ yazi = "ya\0zi" }, "yazi with a NUL")
opens({ label = "a\194\133b" }, "label with a C1 control character (U+0085)")
opens({ label = "my-sidebar " }, "label with a trailing space (Rex would trim it)")
opens({ label = string.rep("\230\170\148", 43) }, "label in CJK (outside the simple rule)")
local rr = load_plugin({ blocks = { LEFT }, view = ROOT_VIEW }, { label = "rex-files-sidecar-my.2_x" })
pcall(rr.actions.files_toggle.run, CTX)
local sp = last_call(rr, "new_split")
check("a label in the namespace (rex-files-sidecar + letters, digits, - _ .) is used as given",
  sp and sp.layout.block.label == "rex-files-sidecar-my.2_x")

print("3c. labels always stay in rex-files-sidecar's own namespace")
local function label_of(opts, blocks)
  local rr = load_plugin({ blocks = blocks or { LEFT }, view = ROOT_VIEW }, opts)
  local name = next(rr.actions)
  pcall(rr.actions[name].run, CTX)
  local sp = last_call(rr, "new_split")
  return sp and sp.layout.block.label, rr
end
check("default label is rex-files-sidecar", label_of({}) == "rex-files-sidecar")
check("another name gets its own label: rex-files-sidecar.notes", label_of({ name = "notes" }) == "rex-files-sidecar.notes")
check("name = \"dev\" can't collide with the DEV label rex-files-sidecar-dev", label_of({ name = "dev" }) == "rex-files-sidecar.dev")
check("label = \"rex-files-sidecar-mine\" is used as given", label_of({ label = "rex-files-sidecar-mine" }) == "rex-files-sidecar-mine")
local lbl, rs = label_of({ label = "shell" })
check("label = \"shell\" (Rex's label for every plain pane): refused, warning", lbl == "rex-files-sidecar" and has_log(rs, "label"))
local closed_shell = false
for _, c in ipairs(rs.calls) do if c.m == "block.close" and c.a.block_id == "b1" then closed_shell = true end end
check("label = \"shell\": the user's shell pane is never closed", not closed_shell)
check("label = \"Notes Panel\": falls back to the instance's own label",
  label_of({ name = "notes", label = "Notes Panel" }) == "rex-files-sidecar.notes")
for _, bad in ipairs({ "Files-Toggle", "" }) do
  local rb = load_plugin({}, { name = bad })
  check(("name = %q never takes over files_toggle"):format(bad), rb.actions.files_toggle == nil and rb.actions.files_toggle_custom ~= nil)
end
r, ok = load_plugin({}, { path = { "/a", nil, "/c", x = "/d" } })
check("path = { \"/a\", nil, \"/c\", x = \"/d\" } (a hole): loads with a warning", ok and has_log(r, "path"))

print("3d. sidebars are recognised by label alone, whatever runs in them")
local SIDE = { block_id = "s1", label = "rex-files-sidecar", window_id = "w1" }
for _, prog in ipairs({ "yazi", "bash", "/bin/sh", "login" }) do
  local rc = load_plugin({ blocks = { LEFT, SIDE }, view = ROOT_VIEW, children = { b1 = "login", s1 = prog } }, {})
  pcall(rc.actions.files_toggle.run, CTX)
  local c = last_call(rc, "block.close")
  check(("a sidebar whose program is %s (%s) is closed"):format(prog,
    prog == "login" and "as Rex restores it after a restart" or prog == "bash" and "a wrapper script" or "running"),
    c and c.block_id == "s1")
end
local rl = load_plugin({ blocks = { LEFT, { block_id = "x1", label = "shell", window_id = "w1" } }, view = ROOT_VIEW }, { label = "shell" })
pcall(rl.actions.files_toggle.run, CTX)
check("a plain pane (label shell) is never closed", last_call(rl, "block.close") == nil)

print("4. Rex: the normal case")
r = load_plugin({ blocks = { LEFT }, view = ROOT_VIEW }, { key = "ctrl+b>e" })
local run_ok = pcall(r.actions.files_toggle.run, CTX)
split = last_call(r, "new_split")
check("opens a split", run_ok and split ~= nil)
check("beside the tab's outermost split, 30% wide, labelled rex-files-sidecar",
  split and split.anchor_id == "sp1" and split.ratio == 0.7 and split.layout.block.label == "rex-files-sidecar")

print("5. Rex: session.view missing or failing -> split the focused pane instead")
r = load_plugin({ blocks = { LEFT }, view = nil }, { key = "ctrl+b>e" })
run_ok = pcall(r.actions.files_toggle.run, CTX)
split = last_call(r, "new_split")
check("still opens, anchored to the focused pane", run_ok and split and split.anchor_id == "b1")

print("6. Rex: no rex.call -> a clear message instead of a Lua error")
r, ok = load_plugin({ blocks = { LEFT, { block_id = "b2", label = "rex-files-sidecar", window_id = "w1" } }, view = ROOT_VIEW, no_call = true }, {})
check("loads, with a warning at setup", ok and has_log(r, "rex.call"))
local err
run_ok, err = pcall(r.actions.files_toggle.run, CTX)
check("closing fails with a message that says what to do", not run_ok and tostring(err):find("close", 1, true) ~= nil
  and not tostring(err):find("attempt to call", 1, true))

print()
print(("Result: %d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
