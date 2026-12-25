-- lua tests/snap.test.lua
-- Snap layouts as Hyprland runs them, with a stand-in for Hyprland: windows, its dwindle layout,
-- the native plugin's place(), settings and rules.

local W, H, GAP, HALF = 1920, 1054, 10, 5
local world, liftoff

-- The dwindle layout: per workspace a tree, in which a tile is cut in two for each that comes.
local function find(id, n, up)
  if not n then return end
  if n.id then if n.id == id then return n, up end return end
  local a, b = find(id, n[1], n)
  if a then return a, b end
  return find(id, n[2], n)
end
local function above(n, from)
  if not from or from.id then return end
  if from[1] == n or from[2] == n then return from end
  return above(n, from[1]) or above(n, from[2])
end
local function swap(ws, up, n, by) if up then up[up[1] == n and 1 or 2] = by else world.trees[ws] = by end end
local function untile(w)
  local ws = w.workspace.id
  local n, up = find(w.address, world.trees[ws])
  if not n then return end
  if not up then world.trees[ws] = nil return end
  swap(ws, above(up, world.trees[ws]), up, up[1] == n and up[2] or up[1])
end
local function tile(w, onto, side)
  local ws, root = w.workspace.id, world.trees[w.workspace.id]
  local new = { id = w.address }
  if not root then world.trees[ws] = new return end
  local n, up
  if onto then n, up = find(onto.address, root) else n = root while not n.id do up, n = n, n[2] end end
  local first, ratio = side == "l" or side == "u", world.config["dwindle.default_split_ratio"]
  if world.config["dwindle.split_bias"] == 1 and first then ratio = 2 - ratio end
  swap(ws, up, n, { top = side == "d" or side == "u", ratio = ratio, first and new or n, first and n or new })
end
local function boxes(ws)
  local out, room = {}, { GAP, GAP, W - 2 * GAP, H - 2 * GAP }
  for _, r in ipairs(world.rules) do
    if r.on and r.workspace == ("r[%d-%d]"):format(ws, ws) then
      local g = r.gaps_out
      room = { g.left, g.top, W - g.left - g.right, H - g.top - g.bottom }
    end
  end
  local function go(n, x, y, w, h)
    if n.id then
      -- Whole gaps along the edges, half ones between.
      local l, t = x > room[1] + 1 and HALF or 0, y > room[2] + 1 and HALF or 0
      local r, b = x + w < room[1] + room[3] - 1 and HALF or 0, y + h < room[2] + room[4] - 1 and HALF or 0
      out[n.id:sub(3)] = ("%d,%d %dx%d"):format(math.floor(x + l + 0.5), math.floor(y + t + 0.5), math.floor(w - l - r + 0.5), math.floor(h - t - b + 0.5))
    elseif n.top then go(n[1], x, y, w, h / 2 * n.ratio); go(n[2], x, y + h / 2 * n.ratio, w, h - h / 2 * n.ratio)
    else go(n[1], x, y, w / 2 * n.ratio, h); go(n[2], x + w / 2 * n.ratio, y, w - w / 2 * n.ratio, h) end
  end
  if world.trees[ws] then go(world.trees[ws], table.unpack(room)) end
  return out
end

local function window(name, ws, more)
  local w = { address = "0x" .. name, workspace = { id = ws, name = tostring(ws) }, mapped = true, hidden = false, floating = false, fullscreen = 0, focus_history_id = 0 }
  for k, v in pairs(more or {}) do w[k] = v end
  return w
end
local function wait()
  for _ = 1, 5 do local due = world.timers; world.timers = {}; for _, f in ipairs(due) do f() end end
end
local function start(windows)
  world = { windows = {}, trees = {}, rules = {}, timers = {}, hooks = {}, said = {}, asked = {},
    config = { ["dwindle.use_active_for_splits"] = false, ["dwindle.default_split_ratio"] = 1.2, ["dwindle.split_bias"] = 1,
      ["general.gaps_out"] = { left = GAP, right = GAP, top = GAP, bottom = GAP }, ["general.gaps_in"] = { left = HALF, right = HALF, top = HALF, bottom = HALF } } }
  local function call(name) return function(a) return { name = name, a = a } end end
  local dsp = { window = {}, event = call("event"), submap = call("submap"), focus = call("focus") }
  for _, n in ipairs({ "move", "float", "fullscreen", "alter_zorder", "set_prop" }) do dsp.window[n] = call(n) end
  local function by(s) if type(s) == "table" then return s end for _, w in ipairs(world.windows) do if "address:" .. w.address == s then return w end end end
  _G.hl = {
    dsp = dsp, layer_rule = function() end, exec_cmd = function() end, unbind = function() end, bind = function() end, define_submap = function() end,
    get_current_submap = function() return "" end, on = function(name, f) world.hooks[name] = f end,
    timer = function(f, o) assert(o.timeout > 0); table.insert(world.timers, f) end,
    get_windows = function() return world.windows end, get_window = by, get_layers = function() return {} end,
    get_config = function(key) return world.config[key] end,
    config = function(t) for k, v in pairs(t.dwindle) do world.config["dwindle." .. k] = v end end,
    workspace_rule = function(r) r.on = true; r.set_enabled = function(self, on) self.on = on end; table.insert(world.rules, r); return r end,
    dispatch = function(d)
      local w = d.name ~= "event" and by(d.a.window)
      if d.name == "event" then table.insert(world.said, d.a)
      elseif d.name == "move" then
        assert(d.a.follow == false, "nobody is taken along")
        if not w.floating then untile(w) end
        w.workspace = { id = math.tointeger(tonumber(d.a.workspace)), name = d.a.workspace }
        if not w.floating then tile(w) end
        world.hooks["window.move_to_workspace"](w, w.workspace)
      elseif d.name == "float" then assert(d.a.action == "off"); if w.floating then w.floating = false; tile(w) end
      elseif d.name == "fullscreen" then assert(d.a.action == "unset" and (d.a.mode == "maximized") == (w.fullscreen == 1)); w.fullscreen = 0
      else error("not asked for: " .. d.name) end
    end,
    plugin = { liftoff = { bind = function() end, place = function(id, onto, side)
      assert(not id:find("x") and not onto:find("x"), "plain addresses")
      assert(world.config["dwindle.use_active_for_splits"], "or it goes by the pointer")
      local a, b = by("address:0x" .. id), by("address:0x" .. onto)
      if world.broken then error("place") end
      for _, w in ipairs(world.windows) do if w.workspace.id == a.workspace.id and w.fullscreen ~= 0 then return false end end
      if a.floating or b.floating or a.workspace.id ~= b.workspace.id then return false end
      untile(a); tile(a, b, side)
      return true
    end } },
  }
  liftoff = dofile("native/liftoff.lua")
  for _, w in ipairs(windows) do table.insert(world.windows, w); if not w.floating then tile(w) end end
end
local function plan(more)
  local p = { ws = 1, w = W, h = H, all = {}, steps = {}, left = 0, top = 0, right = 0, bottom = 0, away = {}, to = 0 }
  for k, v in pairs(more) do p[k] = v end
  return p
end
local HALVES = { all = { "0xa", "0xb" }, steps = { { "0xb", "0xa", "r", 0.5 } } }
local A_ALONE = { all = { "0xa" }, right = 0.5 }
local function with(t, more) local o = {} for k, v in pairs(t) do o[k] = v end for k, v in pairs(more) do o[k] = v end return o end

local passed, failed = 0, 0
local function test(name, f)
  local ok, err = pcall(f)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL  " .. name .. "\n      " .. tostring(err)) end
end
local function same(got, want) if got ~= want then error(("\n      got   %s\n      want  %s"):format(got, want), 2) end end
local function is(ws, want)
  local got = {}
  for id, b in pairs(boxes(ws)) do table.insert(got, id .. " " .. b) end
  table.sort(got)
  if table.concat(got, ", ") ~= want then error(("\n      got   %s\n      want  %s"):format(table.concat(got, ", "), want), 2) end
end

test("two windows, a half each, whatever the split was", function()
  start({ window("b", 1), window("a", 1) }); liftoff.snap(plan(HALVES)); wait()
  is(1, "a 10,10 945x1034, b 965,10 945x1034")
  same(table.concat(world.said, ","), "liftoffsnapped")
end)
test("two thirds and one, and quarters", function()
  start({ window("a", 1), window("b", 1) }); liftoff.snap(plan({ all = { "0xa", "0xb" }, steps = { { "0xb", "0xa", "r", 2 / 3 } } }))
  is(1, "a 10,10 1262x1034, b 1282,10 628x1034")
  start({ window("a", 1), window("b", 1), window("c", 1), window("d", 1) })
  liftoff.snap(plan({ all = { "0xa", "0xc", "0xb", "0xd" }, steps = { { "0xb", "0xa", "r", 0.5 }, { "0xc", "0xa", "d", 0.5 }, { "0xd", "0xb", "d", 0.5 } } }))
  is(1, "a 10,10 945x512, b 965,10 945x512, c 10,532 945x512, d 965,532 945x512")
end)
test("the user's own settings are back afterwards, also when it goes wrong", function()
  for _, broken in ipairs({ false, true }) do
    start({ window("a", 1), window("b", 1) }); world.broken = broken; liftoff.snap(plan(HALVES))
    same(world.config["dwindle.use_active_for_splits"], false); same(world.config["dwindle.default_split_ratio"], 1.2); same(world.config["dwindle.split_bias"], 1)
  end
end)
test("windows come from elsewhere, and out of floating, minimized or fullscreen", function()
  start({ window("a", 1, { floating = true }), window("b", 3), window("c", 1, { fullscreen = 1 }) }); world.windows[2].workspace = { id = -98, name = "special:minimized" }; world.trees = {}
  tile(world.windows[2]); tile(world.windows[3])
  liftoff.snap(plan(with(HALVES, { away = { "0xc" }, to = 4 })))
  is(1, "a 10,10 945x1034, b 965,10 945x1034"); is(4, "c 10,10 1900x1034")
  start({ window("a", 1, { fullscreen = 2 }), window("b", 1) }); liftoff.snap(plan(HALVES)); is(1, "a 10,10 945x1034, b 965,10 945x1034")
end)
test("a window that closed meanwhile is left out", function()
  start({ window("a", 1), window("c", 1) }); liftoff.snap(plan({ all = { "0xa", "0xb", "0xc" }, steps = { { "0xc", "0xa", "r", 0.5 } } }))
  is(1, "a 10,10 945x1034, c 965,10 945x1034")
end)
test("a spot stays empty, and the window beside it is where it would be with one there", function()
  start({ window("a", 1) }); liftoff.snap(plan(A_ALONE)); wait(); is(1, "a 10,10 945x1034")
  liftoff.snap(plan({ all = { "0xa" }, left = 0.5, top = 0.5 })); wait(); is(1, "a 965,532 945x512")
  local on = 0; for _, r in ipairs(world.rules) do if r.on then on = on + 1 end end; same(on, 1)
end)
test("until a window comes there, or goes", function()
  start({ window("a", 1) }); liftoff.snap(plan(A_ALONE)); wait()
  local new = window("n", 1); table.insert(world.windows, new); world.config["dwindle.default_split_ratio"] = 1; tile(new, world.windows[1], "r"); world.hooks["window.open"](new); wait()
  is(1, "a 10,10 945x1034, n 965,10 945x1034")
  start({ window("a", 1), window("b", 2) }); liftoff.snap(plan(A_ALONE)); wait()
  hl.dispatch(hl.dsp.window.move({ window = world.windows[2], workspace = "1", follow = false })); wait(); same(world.rules[1].on, false)
  start({ window("a", 1) }); liftoff.snap(plan(A_ALONE)); wait()
  local gone = table.remove(world.windows, 1); untile(gone); world.hooks["window.close"](gone); wait(); same(world.rules[1].on, false)
end)
test("windows elsewhere change nothing about it", function()
  start({ window("a", 1), window("b", 2) }); liftoff.snap(plan(A_ALONE)); wait()
  local new = window("n", 2); table.insert(world.windows, new); tile(new); world.hooks["window.open"](new); wait(); same(world.rules[1].on, true)
end)
test("nor does a workspace keep it that trades its number for another", function()
  start({ window("a", 1), window("b", 2) }); liftoff.snap(plan(A_ALONE)); wait()
  world.windows[1].workspace, world.windows[2].workspace = world.windows[2].workspace, world.windows[1].workspace
  liftoff.check(); wait(); same(world.rules[1].on, false)
end)
test("filled after all, nothing is kept free", function()
  start({ window("a", 1), window("b", 2) }); liftoff.snap(plan(A_ALONE)); wait(); liftoff.snap(plan(HALVES)); wait()
  is(1, "a 10,10 945x1034, b 965,10 945x1034"); same(world.rules[1].on, false); same(#world.rules, 1)
end)
test("without the native plugin nothing happens", function()
  start({ window("a", 1), window("b", 2) }); hl.plugin = nil; liftoff.snap(plan(HALVES)); same(world.windows[2].workspace.id, 2)
end)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0)
