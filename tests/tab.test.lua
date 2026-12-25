-- lua tests/tab.test.lua
-- Alt + Tab as Hyprland runs it, with a stand-in for Hyprland: windows, keys and a clock.

local HERE, OTHER = { id = 1, name = "1" }, { id = 2, name = "2" }
-- Special ones have no number.
local function special(name) return { name = "special:" .. name, special = true } end
local DOWN = special("minimized")
local ALT, ALT_R, CTRL, SUPER, TAB, LETTER = 64, 108, 37, 133, 23, 38

local world -- what the stand-in knows and what was asked of it
local liftoff -- what the file gives back

local function window(name, used, workspace, more)
  local w = { address = "0x" .. name, class = name, focus_history_id = used, workspace = workspace, monitor = { id = 0 },
    size = { x = 1100, y = 700 }, mapped = true, hidden = false, pinned = false, floating = true, fullscreen = 0 }
  for k, v in pairs(more or {}) do w[k] = v end
  return w
end

local function start(windows, more)
  world = { windows = windows, binds = {}, hooks = {}, timers = {}, did = {}, now = 0, layers = { { namespace = "liftoff", keyboard_interactivity = 0 } } }
  for k, v in pairs(more or {}) do world[k] = v end
  local dsp = { window = {} }
  local function call(name) return function(a) return { name = name, a = a } end end
  dsp.focus, dsp.event, dsp.global = call("focus"), call("event"), call("global")
  for _, n in ipairs({ "move", "alter_zorder", "set_prop", "tag" }) do dsp.window[n] = call(n) end
  local function find(s)
    if type(s) == "table" then return s end
    for _, w in ipairs(world.windows) do if "address:" .. w.address == s then return w end end
  end
  _G.hl = {
    dsp = dsp,
    layer_rule = function() end,
    exec_cmd = function() end,
    unbind = function(keys) world.binds[keys] = nil end,
    bind = function(keys, f, opts) world.binds[keys] = { f = f, opts = opts or {} } end,
    on = function(name, f) world.hooks[name] = f end,
    timer = function(f, o) table.insert(world.timers, { at = world.now + o.timeout, f = f }) end,
    get_windows = function() return world.windows end,
    get_window = find,
    get_active_window = function()
      if world.active ~= nil then return world.active or nil end
      for _, w in ipairs(world.windows) do if w.focus_history_id == 0 and w.workspace == HERE then return w end end
    end,
    get_active_workspace = function() return HERE end,
    get_active_monitor = function() return { id = 0 } end,
    get_layers = function() return world.layers end,
    dispatch = function(d)
      if type(d) == "function" then return d() end
      local w = type(d.a) == "table" and d.a.window and find(d.a.window)
      local s = d.name .. (w and " " .. w.class or "") .. (d.name == "event" and " " .. d.a or "") .. (d.name == "move" and " to " .. d.a.workspace or "")
      if d.name ~= "set_prop" then table.insert(world.did, s) end
      -- Told a window, the overview comes up and says so. Not while the shell is busy.
      if d.name == "event" and d.a:find("0x") and not world.busy then liftoff.here() end
    end,
  }
  liftoff = dofile("native/liftoff.lua")
end

local function wait(ms)
  world.now = world.now + ms
  local due = {}
  for i = #world.timers, 1, -1 do if world.timers[i].at <= world.now then table.insert(due, 1, table.remove(world.timers, i)) end end
  for _, t in ipairs(due) do t.f() end
end
local function key(code, down) world.hooks["input.keyboard.key"](code, world.now, down and 1 or 0) end
local function tab(back) key(TAB, true); world.binds[back and "ALT + SHIFT + TAB" or "ALT + TAB"].f(); wait(20); key(TAB, false); wait(20) end
local function did() local s = table.concat(world.did, ", "); world.did = {}; return s end

local passed, failed = 0, 0
local function test(name, f)
  local ok, err = pcall(f)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL  " .. name .. "\n      " .. tostring(err)) end
end
local function same(got, want) if got ~= want then error(("\n      got   %s\n      want  %s"):format(got, want), 2) end end

local function some() return { window("mail", 0, HERE), window("code", 1, OTHER), window("photos", 2, DOWN), window("notes", 3, HERE), window("maps", 4, OTHER) } end

-- A quick tap: what Alt + Tab did before Liftoff, and nothing more.

test("a quick tap goes to the window used before on this workspace, without the overview", function()
  start(some()); key(ALT, true); tab(); key(ALT, false); wait(1000)
  same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

test("two quick taps go one further, and round again", function()
  local w = some(); table.insert(w, window("chat", 5, HERE))
  start(w); key(ALT, true); tab(); tab(); key(ALT, false)
  same(did(), "event liftofftab,tap, focus chat, alter_zorder chat")
  start(some()); key(ALT, true); tab(); tab(); key(ALT, false); wait(1000)
  same(did(), "") -- there are two here: this is the one it set off from
end)

test("a quick tap with Shift goes the other way", function()
  local w = some(); table.insert(w, window("chat", 5, HERE))
  start(w); key(ALT, true); tab(true); key(ALT, false)
  same(did(), "event liftofftab,tap, focus chat, alter_zorder chat")
end)

test("a quick tap never leaves this workspace, nor brings a minimized window back", function()
  start({ window("mail", 0, HERE), window("code", 1, OTHER), window("photos", 2, DOWN) }); key(ALT, true); tab(); key(ALT, false); wait(1000)
  same(did(), "")
  start({ window("code", 0, OTHER), window("photos", 1, DOWN) }); key(ALT, true); tab(); key(ALT, false); wait(1000)
  same(did(), "")
end)

test("from something that is not one of them, such as the console, it goes to the first", function()
  local w = some(); w[1].focus_history_id, w[4].focus_history_id = 1, 3
  local console = window("console", 0, special("qconsole"))
  table.insert(w, console)
  start(w, { active = console }); key(ALT, true); tab(); key(ALT, false)
  same(did(), "event liftofftab,tap, focus mail, alter_zorder mail")
end)

test("with nothing in use here, it goes to the last one that was", function()
  start(some(), { active = false }); key(ALT, true); tab(); key(ALT, false)
  same(did(), "event liftofftab,tap, focus mail, alter_zorder mail")
end)

-- Alt kept down: the overview.

test("held, the overview is told where it stands, and it finishes", function()
  start(some()); key(ALT, true); tab(); same(did(), "")
  wait(200); same(did(), "event liftofftab,0xnotes")
  tab(); same(did(), "event liftofftab,0xcode")
  key(ALT, false); same(did(), "event liftofftab,go")
  wait(1000); same(did(), "")
end)

test("this workspace first, then the others, then the minimized ones, and round again", function()
  start(some()); key(ALT, true); tab(); wait(200); tab(); tab(); tab(); tab(); tab()
  same(did(), "event liftofftab,0xnotes, event liftofftab,0xcode, event liftofftab,0xmaps, event liftofftab,0xphotos, event liftofftab,0xmail, event liftofftab,0xnotes")
end)

test("with Shift it goes back, from the first to the last", function()
  start(some()); key(ALT, true); tab(); wait(200); tab(); did(); tab(true); same(did(), "event liftofftab,0xnotes")
  start(some()); key(ALT, true); tab(true); wait(200); same(did(), "event liftofftab,0xphotos")
end)

test("nothing here: it starts with the first one elsewhere", function()
  start({ window("code", 0, OTHER), window("maps", 1, OTHER) }); key(ALT, true); tab(); wait(200)
  same(did(), "event liftofftab,0xcode")
end)

test("left out: small pinned ones, hidden tabs, other monitors, other special workspaces", function()
  start({ window("mail", 0, HERE), window("bubble", 1, HERE, { pinned = true, size = { x = 72, y = 120 } }), window("grouped", 2, HERE, { hidden = true }),
    window("far", 3, { id = 11, name = "11" }, { monitor = { id = 1 } }), window("console", 4, special("qconsole")), window("notes", 5, HERE), window("popped", 6, HERE, { pinned = true }) })
  key(ALT, true); tab(); wait(200); tab(); tab()
  same(did(), "event liftofftab,0xnotes, event liftofftab,0xpopped, event liftofftab,0xmail")
end)

test("one that closed meanwhile is passed over", function()
  start(some()); key(ALT, true); tab(); wait(200); did(); table.remove(world.windows, 2); tab()
  same(did(), "event liftofftab,0xmaps")
end)

test("Tab goes on from where the arrow keys went", function()
  start(some()); key(ALT, true); tab(); wait(200); did()
  liftoff.at("0xmaps"); tab(); same(did(), "event liftofftab,0xphotos")
  liftoff.at("0xgone"); tab(); same(did(), "event liftofftab,0xmail")
  key(ALT, false); did(); liftoff.at("0xmaps"); same(did(), "") -- too late, and no harm
end)

test("alone, or with nothing open, it does nothing", function()
  start({}); key(ALT, true); tab(); wait(500); key(ALT, false); wait(500); same(did(), "")
  start({ window("mail", 0, HERE) }); key(ALT, true); tab(); wait(500); key(ALT, false); wait(500); same(did(), "")
end)

test("the overview already up: no waiting, not even for it to say so", function()
  start(some(), { busy = true, layers = { { namespace = "liftoff", keyboard_interactivity = 1 } } }); key(ALT, true); tab(); key(ALT, false)
  same(did(), "event liftofftab,0xnotes, event liftofftab,go")
end)

test("something fullscreen: the overview is not standing by, but there", function()
  local w = some(); w[1].fullscreen = 2
  start(w, { layers = {} }); key(ALT, true); tab(); wait(200); key(ALT, false)
  same(did(), "event liftofftab,0xnotes, event liftofftab,go")
end)

test("the shell is busy and the overview not there yet: letting go is a quick tap after all", function()
  start(some(), { busy = true }); key(ALT, true); tab(); wait(200); same(did(), "event liftofftab,0xnotes")
  key(ALT, false); same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

test("then, with nowhere to go on this workspace, it only calls the overview off", function()
  start({ window("code", 0, OTHER), window("photos", 1, DOWN) }, { busy = true }); key(ALT, true); tab(); wait(200); did()
  key(ALT, false); same(did(), "event liftofftab,tap")
end)

test("the overview was there and is gone again, as after Esc: letting go changes nothing", function()
  start(some()); key(ALT, true); tab(); wait(200); did()
  key(ALT, false); same(did(), "event liftofftab,go") -- which it no longer listens to
end)

test("the overview says it is there only after Alt was let go: too late, and no harm", function()
  start(some(), { busy = true }); key(ALT, true); tab(); wait(200); key(ALT, false); did()
  key(ALT, true); tab(); liftoff.here(); key(ALT, false) -- by now that would be about the next tap
  same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

test("the overview has the keyboard but has not said so yet: only it can switch now", function()
  start(some(), { busy = true }); key(ALT, true); tab(); wait(200); did()
  world.layers = { { namespace = "liftoff", keyboard_interactivity = 1 } }
  key(ALT, false); same(did(), "event liftofftab,go")
end)

test("no overview there: every tap is a quick one, however long Alt is held", function()
  start(some(), { layers = {} }); key(ALT, true); tab(); wait(600); key(ALT, false)
  same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

-- Knowing when Alt is let go.

test("only letting go of Alt ends it, not of other keys", function()
  start(some()); key(LETTER, true); key(ALT, true); tab(); key(LETTER, false); key(CTRL, true); key(CTRL, false); same(did(), "")
  key(ALT, false); same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

test("a Ctrl that went up unseen, as after Ctrl + Alt + F3, is not waited for", function()
  start(some()); key(CTRL, true); key(ALT, true) -- and off to another console
  key(ALT, true); tab(); key(ALT, false)
  same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

test("an Alt that went up unseen: pressed again, it starts afresh", function()
  local w = some(); table.insert(w, window("chat", 5, HERE))
  start(w); key(ALT, true); tab() -- and off to another console
  key(ALT, true); tab(); key(ALT, false); wait(1000)
  same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

test("whichever key is Alt: the right one, or Super where they trade places", function()
  for _, code in ipairs({ ALT_R, SUPER }) do
    start(some()); key(code, true); tab(); key(code, false)
    same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
  end
end)

test("the config is read again while Alt is held: letting go still ends it", function()
  start(some()); tab(); key(ALT, false)
  same(did(), "event liftofftab,tap, focus notes, alter_zorder notes")
end)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0)
