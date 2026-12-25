-- lua tests/tab.test.lua
-- Alt + Tab as Hyprland runs it, with a stand-in for Hyprland: windows, layers, keys and a clock.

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
local function layer(name, keyboard) return { namespace = name, keyboard_interactivity = keyboard and 1 or 0, mapped = true } end
local function drop(name) for i = #world.layers, 1, -1 do if world.layers[i].namespace == name then world.hooks["layer.closed"](table.remove(world.layers, i)) end end end

-- Reads the file, also a second time in the same world, as a reload does. Some time later.
local minutes = 0
os.time = function() return minutes * 60 end
local function load()
  world.binds, world.hooks, world.timers, world.maps = {}, {}, {}, {}
  minutes = minutes + 1
  liftoff = dofile("native/liftoff.lua")
end

local function start(windows, more)
  world = { windows = windows, did = {}, now = 0, submap = "", layers = { layer("liftoff") }, rules = {} }
  for k, v in pairs(more or {}) do world[k] = v end
  local dsp = { window = {} }
  local function call(name) return function(a) return { name = name, a = a } end end
  dsp.focus, dsp.event, dsp.submap = call("focus"), call("event"), call("submap")
  for _, n in ipairs({ "move", "alter_zorder", "set_prop" }) do dsp.window[n] = call(n) end
  local function find(s)
    if type(s) == "table" then return s end
    for _, w in ipairs(world.windows) do if "address:" .. w.address == s then return w end end
  end
  local binds
  _G.hl = {
    dsp = dsp,
    layer_rule = function(r) world.rules[r.match.namespace] = r end,
    exec_cmd = function() end,
    unbind = function(keys) world.binds[keys] = nil end,
    bind = function(keys, f, opts) (binds or world.binds)[keys] = { f = f, opts = opts or {} } end,
    define_submap = function(name, f) binds = {}; f(); world.maps[name] = binds; binds = nil end,
    get_current_submap = function() return world.submap end,
    on = function(name, f) world.hooks[name] = f end,
    timer = function(f, o) table.insert(world.timers, { at = world.now + o.timeout, f = f }) end,
    get_windows = function() return world.windows end,
    get_window = find,
    get_active_window = function()
      if world.active ~= nil then return world.active or nil end
      for _, w in ipairs(world.windows) do if w.focus_history_id == 0 then return w end end
    end,
    get_active_workspace = function() return HERE end,
    get_layers = function() return world.layers end,
    dispatch = function(d)
      if type(d) == "function" then return d() end
      if d.name == "submap" then world.submap = d.a == "reset" and "" or d.a; return end
      if d.name == "set_prop" then find(d.a.window).no_anim = d.a.value; return end
      if d.name ~= "event" then
        local w = find(d.a.window)
        -- With one of these up, Hyprland gives the keyboard to no window.
        for _, l in ipairs(world.layers) do if d.name == "focus" and l.mapped and l.keyboard_interactivity > 0 then table.insert(world.did, "refused"); return end end
        table.insert(world.did, d.name .. " " .. w.class .. (d.name == "move" and " to " .. (d.a.workspace.name or d.a.workspace) or ""))
        return
      end
      local id, what, address = d.a:match("^liftoffswitch,(%d+),(%a+),?(.*)$")
      assert(id, "not a message the shell knows: " .. d.a)
      assert(#d.a < 1024, "Hyprland cuts off the rest of this")
      if world.turn ~= math.tointeger(tonumber(id)) then world.turn, world.list = math.tointeger(tonumber(id)), {} end
      if what == "list" then for a in address:gmatch("[^,]+") do table.insert(world.list, find("address:" .. a).class) end return end
      table.insert(world.did, what .. (address ~= "" and " " .. find("address:" .. address).class or ""))
      -- The shell: once told to, it shows the view and says so. Not while it is busy.
      if what == "show" and not world.busy then table.insert(world.layers, layer("liftoff-tab", true)); liftoff.here(world.turn) end
    end,
  }
  load()
end

local function wait(ms)
  for _ = 1, ms do
    world.now = world.now + 1
    local due = {}
    for i = #world.timers, 1, -1 do if world.timers[i].at <= world.now then table.insert(due, 1, table.remove(world.timers, i)) end end
    for _, t in ipairs(due) do t.f() end
  end
end
local function key(code, down) world.hooks["input.keyboard.key"](code, world.now, down and 1 or 0) end
local function tab(back)
  local keys = back and "ALT + SHIFT + TAB" or "ALT + TAB"
  key(TAB, true); (world.submap ~= "" and world.maps[world.submap] or world.binds)[keys].f(); wait(15); key(TAB, false); wait(15)
end
local function did() local s = table.concat(world.did, ", "); world.did = {}; return s end
-- What the shell does once a window was picked in the view.
local function picked(name, turn) drop("liftoff-tab"); liftoff.land(turn or world.turn, "0x" .. name) end

local passed, failed = 0, 0
local function test(name, f)
  local ok, err = pcall(f)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL  " .. name .. "\n      " .. tostring(err)) end
end
local function same(got, want) if got ~= want then error(("\n      got   %s\n      want  %s"):format(got, want), 2) end end

-- In the order they come: mail, code, notes, maps and, minimized, photos.
local function some() return { window("mail", 0, HERE), window("code", 1, OTHER), window("photos", 2, DOWN), window("notes", 3, HERE), window("maps", 4, OTHER) } end

-- A quick tap: instant, and nothing is shown.

test("a quick tap goes to the window used before, on any workspace", function()
  start(some()); key(ALT, true); tab(); key(ALT, false)
  same(did(), "ready code, tap, alter_zorder code, focus code")
  wait(1000); same(did(), "")
end)

test("two quick taps go one further, and round again", function()
  start(some()); key(ALT, true); tab(); tab(); key(ALT, false)
  same(did(), "ready code, tap, alter_zorder notes, focus notes")
  start({ window("mail", 0, HERE), window("code", 1, OTHER) }); key(ALT, true); tab(); tab(); key(ALT, false); wait(1000)
  same(did(), "ready code, tap") -- this is the one it set off from
end)

test("with Shift it starts at the far end", function()
  local w = some(); table.remove(w, 3)
  start(w); key(ALT, true); tab(true); key(ALT, false)
  same(did(), "ready maps, tap, alter_zorder maps, focus maps")
end)

test("a minimized window comes last, and back to the workspace in use, without a motion", function()
  start(some()); key(ALT, true); tab(true); key(ALT, false)
  same(did(), "ready photos, tap, move photos to 1, alter_zorder photos, focus photos"); same(world.windows[3].no_anim, "1")
  wait(1000); same(world.windows[3].no_anim, "unset"); same(did(), "")
  start({ window("mail", 1, HERE), window("photos", 0, DOWN) }, { active = false }); key(ALT, true); tab(); key(ALT, false)
  same(did(), "ready mail, tap, alter_zorder mail, focus mail")
end)

test("it closed right after coming back: nothing to undo", function()
  start(some()); key(ALT, true); tab(true); key(ALT, false); table.remove(world.windows, 3); wait(1000)
end)

test("one never used comes after all that were, but before the minimized ones", function()
  local w = some(); table.insert(w, 1, window("chat", -1, HERE))
  start(w, { active = w[2] }); key(ALT, true); tab(); same(did(), "ready code"); wait(90); did()
  start(w, { active = w[2] }); key(ALT, true); tab(true); tab(true); key(ALT, false)
  same(did(), "ready photos, tap, alter_zorder chat, focus chat")
end)

test("the console and the scratchpad are among them", function()
  local w = some(); for _, v in ipairs(w) do v.focus_history_id = v.focus_history_id + 1 end
  table.insert(w, window("console", 0, special("qconsole")))
  start(w); key(ALT, true); tab(); key(ALT, false)
  same(did(), "ready mail, tap, alter_zorder mail, focus mail")
  start(w); key(ALT, true); tab(); tab(true); key(ALT, false); same(did(), "ready mail, tap")
end)

test("so are other monitors, pinned windows and the tabs of a group", function()
  start({ window("mail", 0, HERE), window("far", 1, { id = 11, name = "11" }, { monitor = { id = 1 } }), window("popped", 2, HERE, { pinned = true }), window("tab", 3, HERE, { visible = false }) })
  for i, want in ipairs({ "far", "popped", "tab" }) do key(ALT, true); for _ = 1, i do tab(); world.timers = {} end; key(ALT, false); same(did():match("focus (%a+)$"), want) end
end)

test("left out: a small pinned one, such as a dictation bubble, and what is hidden or not there yet", function()
  start({ window("mail", 0, HERE), window("bubble", 1, HERE, { pinned = true, size = { x = 72, y = 120 } }), window("swallowed", 2, HERE, { hidden = true }),
    window("coming", 3, HERE, { mapped = false }), window("nowhere", 4, false), window("notes", 5, HERE) })
  key(ALT, true); tab(); key(ALT, false); same(did(), "ready notes, tap, alter_zorder notes, focus notes")
end)

test("from something that is left out, or with nothing in use, the first one is next", function()
  local w = some(); for _, v in ipairs(w) do v.focus_history_id = v.focus_history_id + 1 end
  table.insert(w, window("bubble", 0, HERE, { pinned = true, size = { x = 72, y = 120 } }))
  start(w); key(ALT, true); tab(); key(ALT, false); same(did(), "ready mail, tap, alter_zorder mail, focus mail")
  start(some(), { active = false }); key(ALT, true); tab(); key(ALT, false); same(did(), "ready mail, tap, alter_zorder mail, focus mail")
end)

test("alone, or with nothing open, it does nothing", function()
  start({}); key(ALT, true); tab(); tab(true); wait(500); key(ALT, false); wait(500); same(did(), "")
  start({ window("mail", 0, HERE) }); key(ALT, true); tab(); tab(); wait(500); key(ALT, false); wait(500); same(did(), "")
end)

test("alone, but not in use: it goes there", function()
  start({ window("mail", 0, OTHER) }, { active = false }); key(ALT, true); tab(); key(ALT, false)
  same(did(), "ready mail, tap, alter_zorder mail, focus mail")
end)

-- Alt kept down: the view.

test("the shell is told which windows, in the same order, before anything else", function()
  start(some()); _G.hl.dispatch = (function(was) return function(d)
    if type(d) == "table" and d.name == "event" and d.a:find(",ready,") then same(table.concat(world.list, " "), "mail code notes maps photos"); world.checked = true end
    return was(d) end end)(_G.hl.dispatch)
  key(ALT, true); tab(); assert(world.checked)
end)

test("however many there are", function()
  local w = {}; for i = 1, 230 do w[i] = window(("%012x"):format(0x55d1a2b3c000 + i), i - 1, HERE) end
  start(w); key(ALT, true); tab(); same(#world.list, 230)
  for i, v in ipairs(w) do same(world.list[i], v.class) end
end)

test("held for 90 ms, the view comes, and it chooses from then on", function()
  start(some()); key(ALT, true); tab(); same(did(), "ready code")
  wait(59); same(did(), ""); wait(1); same(did(), "show code")
  tab(); tab(true); same(did(), "next, prev")
  key(ALT, false); same(did(), "go"); wait(1000); same(did(), "")
  picked("maps"); same(did(), "alter_zorder maps, focus maps")
end)

test("Tab pressed more than once by then: the view starts where that led", function()
  start(some()); key(ALT, true); tab(); tab(); wait(90); same(did(), "ready code, show notes")
end)

test("one that closed meanwhile is passed over", function()
  start(some()); key(ALT, true); tab(); table.remove(world.windows, 4); tab(); wait(90); same(did(), "ready code, show maps")
end)

test("and when it is the last one it came to, nothing goes wrong", function()
  start(some()); key(ALT, true); tab(); did(); table.remove(world.windows, 2); world.did = {}
  _G.hl.dispatch = (function(was) return function(d) if type(d) == "table" and d.name == "event" and d.a:find("0xcode") then return end return was(d) end end)(_G.hl.dispatch)
  key(ALT, false); wait(600); same(did(), "tap")
end)

test("picked with a click or Enter, with Alt still down: letting go changes nothing more", function()
  start(some()); key(ALT, true); tab(); wait(90); did()
  picked("notes"); same(did(), "alter_zorder notes, focus notes")
  key(ALT, false); wait(1000); same(did(), "")
end)

test("a minimized one picked there comes back too", function()
  start(some()); key(ALT, true); tab(); wait(90); key(ALT, false); did()
  picked("photos"); same(did(), "move photos to 1, alter_zorder photos, focus photos")
end)

test("closed with Esc: letting go changes nothing, and Tab starts afresh", function()
  start(some()); key(ALT, true); tab(); wait(90); did(); drop("liftoff-tab"); liftoff.over(world.turn)
  key(ALT, false); wait(1000); same(did(), "")
  start(some()); key(ALT, true); tab(); wait(90); tab(); did(); drop("liftoff-tab"); liftoff.over(world.turn)
  tab(); same(did(), "ready code"); key(ALT, false); same(did(), "tap, alter_zorder code, focus code")
end)

test("kept open with Space: Alt + Tab goes on in there", function()
  start(some()); key(ALT, true); tab(); wait(90); key(ALT, false); did() -- it was told to stay, so it only heard "go"
  local before = world.turn
  key(ALT, true); tab(); same(did(), "join, next"); assert(world.turn > before)
  same(world.submap, ""); liftoff.here(world.turn); same(world.submap, "liftoff") -- the shell says it is still there
  tab(true); wait(500); same(did(), "prev"); key(ALT, false); same(did(), "go")
end)

test("it was on its way out just then: nothing happens", function()
  start(some()); key(ALT, true); tab(); wait(90); key(ALT, false); key(ALT, true); tab(); did()
  liftoff.over(world.turn); key(ALT, false); wait(600); same(did(), "")
end)

-- The shell is slow, or not there.

test("the view was called, but has not come: letting go is a quick tap after all", function()
  start(some(), { busy = true }); key(ALT, true); tab(); wait(300); tab(); same(did(), "ready code, show code, next")
  key(ALT, false); same(did(), "tap, alter_zorder notes, focus notes")
end)

test("it says it is there only after that: too late, and no harm", function()
  start(some(), { busy = true }); key(ALT, true); tab(); wait(300); key(ALT, false); did(); local late = world.turn
  key(ALT, true); tab(); liftoff.here(late); liftoff.over(late); same(world.submap, "")
  key(ALT, false); same(did(), "ready code, tap, alter_zorder code, focus code")
end)

test("Hyprland focuses nothing while the view has the keyboard, so it waits for that to end", function()
  start(some(), { busy = true }); key(ALT, true); tab(); wait(90); did()
  table.insert(world.layers, layer("liftoff-tab", true)); key(ALT, false); same(did(), "tap")
  wait(40); same(did(), ""); drop("liftoff-tab"); wait(5); same(did(), "alter_zorder code, focus code")
end)

test("the same for the overview, when that is up", function()
  start(some(), { layers = { layer("liftoff", true) } }); key(ALT, true); tab(); key(ALT, false); same(did(), "ready code, tap")
  wait(20); same(did(), ""); world.layers = { layer("liftoff") }; wait(5); same(did(), "alter_zorder code, focus code")
end)

test("but not for ever", function()
  start(some(), { layers = { layer("liftoff", true) } }); key(ALT, true); tab(); key(ALT, false); did(); wait(1000)
  same(did(), "alter_zorder code, refused")
end)

test("one that is on its way out no longer has the keyboard", function()
  start(some(), { layers = { { namespace = "liftoff-tab", keyboard_interactivity = 1, mapped = false } } }); key(ALT, true); tab(); key(ALT, false)
  same(did(), "ready code, tap, alter_zorder code, focus code")
end)

test("somewhere else meanwhile: only the last one counts", function()
  start(some(), { layers = { layer("liftoff", true) } }); key(ALT, true); tab(); key(ALT, false); key(ALT, true); tab(); tab(); key(ALT, false); did()
  world.layers = {}; wait(1000); same(did(), "alter_zorder notes, focus notes")
end)

test("an answer about a turn that is over ends nothing, but a window picked there still counts", function()
  start(some()); key(ALT, true); tab(); wait(90); key(ALT, false); local first = world.turn; drop("liftoff-tab")
  key(ALT, true); tab(); wait(90); did(); liftoff.over(first); liftoff.here(first); same(world.submap, "liftoff")
  tab(); same(did(), "next"); drop("liftoff-tab"); did(); liftoff.land(first, "0xmaps"); same(did(), "alter_zorder maps, focus maps")
end)

-- The other shortcuts with Alt wait while the view is up.

test("they do from when it has come until Alt is let go", function()
  start(some()); key(ALT, true); tab(); same(world.submap, ""); wait(90); same(world.submap, "liftoff"); tab(); same(world.submap, "liftoff")
  key(ALT, false); same(world.submap, "")
end)

test("or until it goes by itself", function()
  start(some()); key(ALT, true); tab(); wait(90); liftoff.over(world.turn); same(world.submap, "")
  start(some()); key(ALT, true); tab(); wait(90); picked("maps"); same(world.submap, "")
end)

test("even when the shell is gone all of a sudden", function()
  start(some()); key(ALT, true); tab(); wait(90); did(); drop("liftoff-tab"); same(world.submap, "")
  key(ALT, false); wait(600); same(did(), "")
end)

test("the last view going does not end the next turn", function()
  start(some()); table.insert(world.layers, layer("liftoff-tab")); key(ALT, true); tab(); did(); drop("liftoff-tab"); wait(90); same(did(), "show code")
end)

test("a submap of someone else's is left alone", function()
  start(some(), { submap = "resize", busy = true }); same(world.submap, "resize"); key(ALT, true); world.binds["ALT + TAB"].f(); key(ALT, false); same(world.submap, "resize")
end)

test("the config is read again with the view up: letting go still ends it", function()
  start(some()); key(ALT, true); tab(); wait(90); did(); local before = world.turn
  load(); same(world.submap, "liftoff"); same(did(), "join"); assert(world.turn ~= before)
  tab(); same(did(), "next"); key(ALT, false); same(did(), "go"); same(world.submap, "")
end)

test("or with the view gone: the other shortcuts are back", function()
  start(some(), { submap = "liftoff" }); same(world.submap, ""); same(did(), "")
end)

test("or before it has come: the next one works as always", function()
  start(some()); key(ALT, true); tab(); load(); wait(500); key(ALT, false); did()
  key(ALT, true); tab(); key(ALT, false); same(did(), "ready code, tap, alter_zorder code, focus code")
end)

-- The keys.

test("both are there once, also in there, and run on while Tab is held", function()
  start(some())
  for _, binds in ipairs({ world.binds, world.maps.liftoff }) do
    local n = 0; for _, b in pairs(binds) do n = n + 1; same(b.opts.repeating, true) end; same(n, 2)
    same(binds["ALT + TAB"].opts.description, "Focus on next window"); same(binds["ALT + SHIFT + TAB"].opts.description, "Focus on previous window")
  end
  assert(world.rules["^liftoff-tab$"].no_anim); assert(world.rules["^liftoff$"].no_anim)
end)

test("only letting go of Alt ends it, not of other keys", function()
  start(some()); key(LETTER, true); key(ALT, true); tab(); key(LETTER, false); key(CTRL, true); key(CTRL, false); same(did(), "ready code")
  key(ALT, false); same(did(), "tap, alter_zorder code, focus code")
end)

test("a Ctrl that went up unseen, as after Ctrl + Alt + F3, is not waited for", function()
  start(some()); key(CTRL, true); key(ALT, true) -- and off to another console
  key(ALT, true); tab(); key(ALT, false)
  same(did(), "ready code, tap, alter_zorder code, focus code")
end)

test("an Alt that went up unseen: pressed again, it starts afresh", function()
  start(some()); key(ALT, true); tab(); did() -- and off to another console
  key(ALT, true); same(did(), "tap"); tab(); key(ALT, false); wait(1000)
  same(did(), "ready code, tap, alter_zorder code, focus code")
end)

test("so too with the view up, but then it goes on from there", function()
  start(some()); key(ALT, true); tab(); wait(90); did()
  key(ALT, true); tab(); same(did(), "next"); key(ALT, false); same(did(), "go")
end)

test("whichever key is Alt: the right one, or Super where they trade places", function()
  for _, code in ipairs({ ALT_R, SUPER }) do
    start(some()); key(code, true); tab(); key(code, false)
    same(did(), "ready code, tap, alter_zorder code, focus code")
  end
end)

test("the config was read again while Alt was held: letting go still ends it", function()
  start(some()); tab(); key(ALT, false)
  same(did(), "ready code, tap, alter_zorder code, focus code")
end)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0)
