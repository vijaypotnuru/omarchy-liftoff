-- Written by Liftoff; `setup.sh off` removes it.

-- The overview starts out looking like the desktop, so a fade would only hide
-- the first part of the motion.
hl.layer_rule({ match = { namespace = "^liftoff$" }, no_anim = true, animation = "none" })

-- Three fingers up: follow the fingers if the Hyprland plugin is loaded.
-- Otherwise load.sh makes it open in one motion, from outside: here, replacing a
-- swipe that may not exist would put an error on the screen.
local load = '"${XDG_DATA_HOME:-$HOME/.local/share}/liftoff/load.sh"'
if hl.plugin and hl.plugin.liftoff then
  hl.plugin.liftoff.bind(3)
else
  hl.exec_cmd(load .. " swipe")
end

hl.on("hyprland.start", function() hl.exec_cmd(load) end)

-- Alt + Tab. A quick tap goes back to the window used before on this workspace. That is
-- done right here, so it is instant, nothing moves, and it works without the shell. Only
-- when Alt stays down does the overview come up, and Tab goes through all it shows.
local HOLD = 200 -- ms; a tap is over sooner
local TRAY = "special:minimized"
-- The keys that can be Alt: Ctrl, Alt and Super, which some layouts trade around.
local CAN_BE_ALT = { [37] = true, [64] = true, [105] = true, [108] = true, [133] = true, [134] = true }
local alt  -- the last of those to go down, so Alt as Tab is pressed
local turn -- while Alt is held: the windows to go through, and how far it has come

local function tell(what) hl.dispatch(hl.dsp.event("liftofftab," .. what)) end
local function find(address) return hl.get_window("address:" .. address) end

-- The windows here by when they were last used, then those on this monitor's other
-- workspaces, then the minimized ones. And how many of them are here.
local function windows()
  local here, screen, list, count = hl.get_active_workspace(), hl.get_active_monitor(), {}, 0
  if not here or not screen then return list, count end
  for _, w in ipairs(hl.get_windows()) do
    local ws = w.workspace
    local rank = ws and (ws.name == TRAY and 3 or ws.id == here.id and 1 or not ws.special and w.monitor and w.monitor.id == screen.id and 2)
    -- Something small and pinned, such as a dictation bubble, is always in front.
    local badge = w.pinned and math.min(w.size.x, w.size.y) < 200
    if rank and w.mapped and not w.hidden and not badge then
      table.insert(list, { at = w.address, rank = rank, order = w.focus_history_id })
      if rank == 1 then count = count + 1 end
    end
  end
  table.sort(list, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.order < b.order end)
  return list, count
end

-- Is the overview up already, or at least there to come up? It is not standing by
-- while something is fullscreen.
local function overview()
  for _, layer in ipairs(hl.get_layers()) do
    if layer.namespace == "liftoff" then return true, layer.keyboard_interactivity > 0 end
  end
  local here = hl.get_active_workspace()
  for _, w in ipairs(hl.get_windows()) do
    if here and w.workspace and w.workspace.id == here.id and (w.fullscreen or 0) > 1 then return true, false end
  end
  return false, false
end

-- The window it has come to, going round among the first so many of them.
local function among(t, count) return t.list[(t.n - 1) % count + 1].at end

local function show()
  turn.shown = true
  tell(among(turn, #turn.list))
end

local function step(way)
  local new = not turn
  if new then
    local list, here = windows()
    local used = hl.get_active_window()
    -- It sets off from the window in use. When that is not one of these, such as the
    -- console, or there is none, the first one is next.
    local first = here > 0 and used ~= nil and used.address == list[1].at
    turn = { list = list, here = here, key = alt, n = (first or way < 0) and 1 or 0, alone = #list == 0 or (#list == 1 and first) }
  end
  if turn.alone then return end
  for _ = 1, #turn.list do
    turn.n = turn.n + way
    if find(among(turn, #turn.list)) then break end -- not closed meanwhile
  end
  if turn.shown then return show() end
  if not new then return end
  local there, up = overview()
  if up then return show() end
  local mine = turn
  if there then hl.timer(function() if turn == mine then show() end end, { type = "oneshot", timeout = HOLD }) end
end

-- Alt was let go before the overview came. That may have been called for already, but the
-- shell can be busy, and a tap does not wait for it.
local function tap(t)
  local w, used = t.here > 0 and not t.alone and find(among(t, t.here)) or nil, hl.get_active_window()
  if w and used and used.address == w.address then w = nil end
  -- The overview may be on its way here, or still to a window picked just before.
  if w or t.shown then tell("tap") end
  if not w then return end
  hl.dispatch(hl.dsp.focus({ window = w }))
  hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = w }))
end

-- A shortcut on letting go of Alt only works when nothing else was pressed, so this
-- watches the key itself.
hl.on("input.keyboard.key", function(code, _, state)
  if not CAN_BE_ALT[code] then return end
  if state ~= 0 then
    -- Down again: it went up unseen, as on the way to another console.
    if turn and turn.key == code and not turn.shown then turn = nil end
    alt = code
    return
  end
  if code == alt then alt = nil end
  if not turn or (turn.key and turn.key ~= code) then return end
  local done = turn
  turn = nil
  -- Once the overview has come, it does the switching. And it has to while it holds the
  -- keyboard, because Hyprland focuses no window then.
  local _, up = overview()
  if done.shown and (done.came or up) then tell("go") else tap(done) end
end)

for keys, way in pairs({ ["ALT + TAB"] = 1, ["ALT + SHIFT + TAB"] = -1 }) do
  hl.unbind(keys)
  hl.bind(keys, function() step(way) end, { description = way > 0 and "Focus on next window" or "Focus on previous window" })
end

return {
  -- The overview has come when called.
  here = function() if turn and turn.shown then turn.came = true end end,
  -- The arrow keys move along the overview too, and Tab goes on from there.
  at = function(address)
    for i, w in ipairs(turn and turn.list or {}) do if w.at == address then turn.n = i end end
  end,
}
