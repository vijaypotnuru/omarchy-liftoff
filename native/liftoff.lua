-- Written by Liftoff; `setup.sh off` removes it.

-- The overview starts out looking like the desktop, so a fade would only hide
-- the first part of the motion.
hl.layer_rule({ match = { namespace = "^liftoff$" }, no_anim = true, animation = "none" })
-- What Alt + Tab shows fades in by itself, over a frosted desktop.
hl.layer_rule({ match = { namespace = "^liftoff-tab$" }, no_anim = true, animation = "none", blur = true, ignore_alpha = 0.3 })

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

-- Alt + Tab, the way Fathom does it: every window there is, the last used first. The keys are
-- watched here, and all the switching is done here, so a quick tap is instant and works without
-- the shell. Only when Alt stays down does the view come up, and then the choice is made there.
--
-- What the shell is told, each with the number of the turn it is about:
--   list   the windows to go through, in order; a long list comes in parts
--   ready  Tab was pressed: get the view ready, unseen, at this window
--   show   Alt is still down: show it, at this one
--   next, prev   Tab again
--   go     Alt was let go: go to the one in front
--   tap    Alt was let go before the view had come, and the switch is made already
--   join   the view is up as it is, kept open with Space: this turn goes on in there
-- And what it answers: here, over and land, at the end of this file.
local HOLD = 90 -- ms; a tap is over sooner
local OVERVIEW, VIEW, KEYS = "liftoff", "liftoff-tab", "liftoff" -- two layers and a submap
local TRAY = "special:minimized"
-- The keys that can be Alt: Ctrl, Alt and Super, which some layouts trade around.
local CAN_BE_ALT = { [37] = true, [64] = true, [105] = true, [108] = true, [133] = true, [134] = true }
local alt  -- the last of those to go down, so Alt as Tab is pressed
local turn -- while Alt is held: the windows to go through, and how far it has come
local goal -- where it is going, while something still has the keyboard
local turns = os.time() -- no number comes twice, also when this file is read again

local function number() turns = turns + 1 return turns end
local function tell(t, what, address) hl.dispatch(hl.dsp.event(("liftoffswitch,%d,%s"):format(t.id, what) .. (address and "," .. address or ""))) end
local function find(address) return hl.get_window("address:" .. address) end

-- Every window by when it was last used, those never used after them, and the minimized ones last.
local function windows()
  local list = {}
  for _, w in ipairs(hl.get_windows()) do
    -- Something small and pinned, such as a dictation bubble, is always in front.
    local badge = w.pinned and math.min(w.size.x, w.size.y) < 200
    if w.mapped and w.workspace and not w.hidden and not badge then
      local order = w.focus_history_id
      table.insert(list, { at = w.address, rank = w.workspace.name == TRAY and 3 or order < 0 and 2 or 1, order = order })
    end
  end
  table.sort(list, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.order < b.order end)
  return list
end

-- Does one of ours have the keyboard?
local function up(name)
  for _, layer in ipairs(hl.get_layers()) do
    if (layer.namespace == VIEW or layer.namespace == name) and layer.mapped and layer.keyboard_interactivity > 0 then return true end
  end
  return false
end

-- Goes to a window. Hyprland gives the keyboard to none while the view or the overview has it,
-- and to one of its own choice once they let go, so that comes first.
local function land(address)
  local mine, tries = { address }, 100
  goal = mine
  local function try()
    if goal ~= mine then return end
    if up(OVERVIEW) and tries > 0 then
      tries = tries - 1
      hl.timer(try, { type = "oneshot", timeout = 5 })
      return
    end
    goal = nil
    local w = find(address)
    if not w then return end
    if w.workspace and w.workspace.name == TRAY then
      -- It is simply there again, as from the dock.
      local function still(value) if find(address) then hl.dispatch(hl.dsp.window.set_prop({ prop = "no_anim", value = value, window = "address:" .. address })) end end
      still("1")
      hl.dispatch(hl.dsp.window.move({ workspace = hl.get_active_workspace(), follow = false, window = w }))
      hl.timer(function() still("unset") end, { type = "oneshot", timeout = 400 })
    end
    -- Raising one can give the keyboard to whatever is under the pointer, so focus it last.
    hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = w }))
    hl.dispatch(hl.dsp.focus({ window = w }))
  end
  try()
end

-- The user's other shortcuts with Alt wait while the view is up: these keys are for it then.
local function mute(on)
  if on then hl.dispatch(hl.dsp.submap(KEYS)) elseif hl.get_current_submap() == KEYS then hl.dispatch(hl.dsp.submap("reset")) end
end
local function over() turn = nil; mute(false) end

local function at(t) return t.list[(t.n - 1) % #t.list + 1].at end

local function step(way)
  if not turn and up() then
    turn = { id = number(), key = alt, came = true }
    tell(turn, "join")
  end
  if turn and turn.came then return tell(turn, way > 0 and "next" or "prev") end
  local new = not turn
  if new then
    local list, used = windows(), hl.get_active_window()
    -- It sets off from the window in use. When that is not one of these, or there is none, the
    -- first one is next.
    local first = list[1] and used and used.address == list[1].at
    turn = { id = number(), key = alt, list = list, n = (first or way < 0) and 1 or 0, alone = #list == 0 or (#list == 1 and first) }
  end
  if turn.alone then return end
  for _ = 1, #turn.list do
    turn.n = turn.n + way
    if find(at(turn)) then break end -- not closed meanwhile
  end
  if turn.shown then return tell(turn, way > 0 and "next" or "prev") end
  if not new then return end
  local mine = turn
  -- Hyprland cuts a message off at 1024 characters.
  for i = 1, #mine.list, 50 do
    local part = {}
    for j = i, math.min(i + 49, #mine.list) do table.insert(part, mine.list[j].at) end
    tell(mine, "list", table.concat(part, ","))
  end
  tell(mine, "ready", at(mine))
  hl.timer(function()
    if turn ~= mine then return end
    mine.shown = true
    tell(mine, "show", at(mine))
  end, { type = "oneshot", timeout = HOLD })
end

-- Alt was let go.
local function finish()
  local t = turn
  over()
  if t.alone then return end
  if t.came then return tell(t, "go") end
  -- The view may have been called for already, but the shell can be busy, and a tap does not
  -- wait for it.
  tell(t, "tap")
  local used = hl.get_active_window()
  if not (used and used.address == at(t)) then land(at(t)) end
end

-- A shortcut on letting go of Alt only works when nothing else was pressed, so this watches the
-- key itself. It comes before Hyprland looks for a shortcut, so one that waits for Alt to be let
-- go, such as push-to-talk, is heard again by then.
hl.on("input.keyboard.key", function(code, _, state)
  if not CAN_BE_ALT[code] then return end
  if state ~= 0 then
    -- Down again: it went up unseen, as on the way to another console.
    if turn and turn.key == code and not turn.shown and not turn.came then
      if not turn.alone then tell(turn, "tap") end
      turn = nil
    end
    alt = code
    return
  end
  if code == alt then alt = nil end
  if turn and (not turn.key or turn.key == code) then finish() end
end)
-- The shell can be gone all of a sudden, and the view with it.
hl.on("layer.closed", function(layer) if layer.namespace == VIEW and turn and turn.came then over() end end)

local function bind()
  for keys, way in pairs({ ["ALT + TAB"] = 1, ["ALT + SHIFT + TAB"] = -1 }) do
    hl.bind(keys, function() step(way) end, { description = way > 0 and "Focus on next window" or "Focus on previous window", repeating = true })
  end
end
hl.unbind("ALT + TAB")
hl.unbind("ALT + SHIFT + TAB")
bind()
hl.define_submap(KEYS, bind)

-- Hyprland keeps its submap when it reads the config again. If Alt was down just then, with the
-- view up, this goes on with it.
if hl.get_current_submap() == KEYS then
  if up() then
    turn = { id = number(), came = true }
    tell(turn, "join")
  else
    mute(false)
  end
end

-- Snap layouts: the shell says which windows a workspace has, and how to divide it among them.
-- Hyprland's dwindle layout cuts a tile in two for every window that comes, in halves. The native
-- plugin's place() says where to cut, and for as long as that takes the config says what share
-- the tile keeps. So these are tiles like any other, to be resized and moved as always.
local free = {} -- workspace -> the rule that keeps part of it empty, and for which windows

local function there(ws, left)
  local ids = {}
  for _, w in ipairs(hl.get_windows()) do
    if w.mapped and not w.hidden and not w.floating and w.workspace and w.workspace.id == ws and w.address ~= left then table.insert(ids, w.address) end
  end
  table.sort(ids)
  return table.concat(ids, " ")
end
local function fill(ws)
  if free[ws] then free[ws].rule:set_enabled(false) end
  free[ws] = nil
end
-- Once a window comes or goes there, the workspace is shared out in the usual way again. A move
-- is not over yet when it is announced.
local function check()
  hl.timer(function() for ws, f in pairs(free) do if there(ws) ~= f.windows then fill(ws) end end end, { type = "oneshot", timeout = 1 })
end
hl.on("window.open", check)
hl.on("window.close", check)
hl.on("window.move_to_workspace", check)

-- Nothing in the layout can be empty, but gaps can be as large as you like.
local function keep_free(p)
  local out, within = hl.get_config("general.gaps_out"), hl.get_config("general.gaps_in")
  local w, h, gaps = p.w - out.left - out.right, p.h - out.top - out.bottom, {}
  local function gap(side, share, of) gaps[side] = out[side] + (share > 0 and math.floor(of * share + 0.5) + within[side] or 0) end
  gap("left", p.left, w); gap("right", p.right, w); gap("top", p.top, h); gap("bottom", p.bottom, h)
  -- As a range: a rule for just the number would become part of one the user has for it.
  free[p.ws] = { windows = there(p.ws), rule = hl.workspace_rule({ workspace = ("r[%d-%d]"):format(p.ws, p.ws), gaps_out = gaps }) }
end

-- p.ws the workspace, p.w and p.h how large it is, p.all its windows, p.steps how to divide it:
-- { window, the one it goes beside, "r" or "d", the share that one keeps }. p.left, p.top, p.right
-- and p.bottom are the shares that stay empty. The windows in p.away go to workspace p.to.
local function snap(p)
  local place = hl.plugin and hl.plugin.liftoff and hl.plugin.liftoff.place
  if not place then return end
  fill(p.ws)
  local function go(address, ws)
    local w = find(address)
    if w and not (w.workspace and w.workspace.id == ws) then hl.dispatch(hl.dsp.window.move({ workspace = tostring(ws), follow = false, window = w })) end
  end
  for _, address in ipairs(p.away) do go(address, p.to) end
  for _, address in ipairs(p.all) do go(address, p.ws) end
  for _, w in ipairs(hl.get_windows()) do
    if w.workspace and w.workspace.id == p.ws and (w.fullscreen or 0) ~= 0 then hl.dispatch(hl.dsp.window.fullscreen({ mode = w.fullscreen == 1 and "maximized" or "fullscreen", action = "unset", window = w })) end
  end
  for _, address in ipairs(p.all) do
    local w = find(address)
    if w and w.floating then hl.dispatch(hl.dsp.window.float({ action = "off", window = w })) end
  end
  -- The tile to cut is looked for by where it is, not by what is under the pointer.
  local was = {}
  for _, key in ipairs({ "use_active_for_splits", "default_split_ratio", "split_bias" }) do was[key] = hl.get_config("dwindle." .. key) end
  pcall(function()
    for _, s in ipairs(p.steps) do
      hl.config({ dwindle = { use_active_for_splits = true, default_split_ratio = 2 * s[4], split_bias = 0 } })
      place(s[1]:gsub("^0x", ""), s[2]:gsub("^0x", ""), s[3])
    end
  end)
  hl.config({ dwindle = was })
  if p.left + p.top + p.right + p.bottom > 0 then keep_free(p) end
  -- A rule changes the layout a moment later, and Hyprland has no event for that.
  hl.timer(function() hl.dispatch(hl.dsp.event("liftoffsnapped")) end, { type = "oneshot", timeout = 1 })
end

return {
  snap = snap,
  -- Workspaces traded numbers, and a rule goes by number.
  check = check,
  -- The view is up.
  here = function(id)
    if not turn or turn.id ~= id then return end
    turn.came = true
    mute(true)
  end,
  -- It was closed without going anywhere.
  over = function(id) if turn and turn.id == id then over() end end,
  -- This window was picked in it.
  land = function(id, address)
    if turn and turn.id == id then over() end
    land(address)
  end,
}
