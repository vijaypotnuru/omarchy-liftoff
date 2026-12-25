import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "lib/Layout.js" as Layout

// Everything Liftoff knows about, and does to, the real desktop.
Item {
  id: root

  // Set while the overview is up: only then is it worth following changes.
  property bool watching: false
  property int borderSize: 2

  signal changed()
  signal swipe(string kind, real a, real b)
  signal toggled()
  signal closeKey()  // Super + W while the overview is up
  signal grab(bool down) // Super + left button, over the overview
  signal focused(string id)
  signal moveKey(int slot) // a key that moves a window to that one of the ten
  signal went(int n) // another workspace is in front now
  signal rested() // something about the windows changed a moment ago
  // Alt + Tab, from native/liftoff.lua: see there. The windows are those it is about.
  signal switching(real turn, string what, var windows)

  // Something fullscreen gets the screen to itself while the overview is closed.
  // Something maximized does not: the bar is still there. Hyprland says both are
  // fullscreen, and tells them apart by number: 1 is maximized, 2 and 3 are not.
  readonly property bool fullscreen: covered(Hyprland.focusedMonitor)
  function covered(m) {
    var ws = m ? m.activeWorkspace : null
    return !!ws && ws.hasFullscreen && root.windows().some(function(t) {
      var o = t.lastIpcObject
      return !!o && !!o.workspace && o.workspace.id === ws.id && o.fullscreen > 1
    })
  }

  // A live picture of one window, at whatever size it is given.
  readonly property Component picture: Component {
    ScreencopyView {
      property string windowId: ""
      readonly property var toplevel: root.toplevelFor(windowId)
      readonly property bool ready: hasContent
      property bool dropped: false
      captureSource: toplevel && !dropped ? toplevel.wayland : null
      live: false
      // `ready` again once there is a picture from after this call.
      function renew() { dropped = true; dropped = false }

      // Hyprland refuses a picture when the window is resized while it is being
      // taken, and then nothing asks for another. So ask again: at once when a
      // picture is lost, and now and then while one is overdue.
      property bool lost: false
      property int tries: 0
      onHasContentChanged: {
        lost = !hasContent && !dropped
        if (hasContent) tries = 0
      }
      onToplevelChanged: tries = 0
      // One that would not close may show nothing, though it says it has content.
      readonly property bool hush: root.hushed[windowId] === true
      onHushChanged: if (!hush && toplevel) renew()
      Timer {
        interval: parent.lost ? 30 : 400
        repeat: true
        running: parent.toplevel !== null && !root.hushed[parent.windowId] && !parent.hasContent && parent.tries < 10
        onTriggered: { parent.tries++; parent.lost = false; parent.renew() }
      }
      paintCursor: false
    }
  }

  // An answer from Hyprland that was on its way while a window closed makes
  // Quickshell list that window again, for good. So keep count of what is gone:
  // as it closes, and by asking what there really is once things are quiet.
  property var gone: ({})
  function plain(address) { return String(address).replace(/^0x/, "") }
  function windows() { return Hyprland.toplevels.values.filter(function(t) { return !root.gone[plain(t.address)] }) }
  property var asked: []
  function sweep() {
    if (census.running) return
    asked = windows().map(function(t) { return plain(t.address) })
    census.running = true
  }
  Process {
    id: census
    command: ["hyprctl", "-j", "clients"]
    stdout: StdioCollector {
      onStreamFinished: {
        var there = {}, lost = false
        try { JSON.parse(text).forEach(function(c) { there[root.plain(c.address)] = true }) } catch (e) { return }
        // Only those known before asking: a newer one is not in the answer yet.
        root.asked.forEach(function(id) { if (!there[id]) { root.gone[id] = true; lost = true } })
        root.asked = []
        if (lost) { settle.restart(); if (!root.watching) root.rested() }
      }
    }
  }

  function toplevelFor(id) {
    var all = root.windows()
    for (var i = 0; i < all.length; i++) if (String(all[i].address) === id) return all[i]
    return null
  }

  function refresh() {
    Hyprland.refreshMonitors()
    Hyprland.refreshWorkspaces()
    Hyprland.refreshToplevels()
  }

  // The focused monitor's workspaces and windows. Window rects are relative to
  // the area left over by the bar; hidden group tabs and special workspaces
  // (the Quake console, the scratchpad) are left out. Minimized windows come last,
  // whichever monitor they were on: this is the one they would come back to.
  function snapshot() {
    var m = Hyprland.focusedMonitor
    if (!m || !m.activeWorkspace || !(m.scale > 0)) return null
    var ipc = m.lastIpcObject || {}, turned = (ipc.transform || 0) % 2 === 1
    var w = (turned ? m.height : m.width) / m.scale, h = (turned ? m.width : m.height) / m.scale
    var r = !covered(m) && ipc.reserved || [0, 0, 0, 0] // fullscreen, there is no bar to leave alone
    var area = { x: r[0], y: r[1], w: w - r[0] - r[2], h: h - r[1] - r[3] }
    var cur = m.activeWorkspace.id, wins = [], low = [], ids = [cur], all = root.windows()
    for (var i = 0; i < all.length; i++) {
      var t = all[i], o = t.lastIpcObject, ws = o && o.workspace, down = !!ws && ws.name === tray
      if (!o || !o.size || !ws || !(down || (ws.id > 0 && o.monitor === m.id))) continue
      if (o.hidden || o.mapped === false || !(o.size[0] > 0) || !(o.size[1] > 0)) continue
      if (!down && ids.indexOf(ws.id) === -1) ids.push(ws.id)
      var list = down ? low : wins
      list.push({
        id: String(t.address), ws: down ? Layout.DOWN : ws.id, title: String(t.title || ""), cls: String(o.class || o.initialClass || ""),
        x: o.at[0] - m.x - area.x, y: o.at[1] - m.y - area.y, w: o.size[0], h: o.size[1],
        floating: o.floating === true, full: o.fullscreen > 0, order: o.focusHistoryID === undefined ? 999 : o.focusHistoryID
      })
    }
    ids.sort(function(a, b) { return a - b })
    return { monitor: m.name, at: { x: m.x, y: m.y }, w: w, h: h, area: area, cur: cur, ids: ids, wins: wins.concat(low) }
  }

  // Omarchy gives each monitor its own ten workspaces: stay inside them.
  function freeWorkspace(cur) {
    var used = {}, all = root.used()
    for (var i = 0; i < all.length; i++) used[all[i]] = true
    var base = Math.floor((cur - 1) / 10) * 10
    for (var n = base + 1; n <= base + 10; n++) if (!used[n]) return n
    return 0
  }

  function target(id) {
    return /^(0x)?[0-9a-f]+$/i.test(id) ? "window = \"address:" + (id.indexOf("0x") === 0 ? id : "0x" + id) + "\"" : ""
  }
  // On an empty workspace no window has the keyboard, least of all a hidden one.
  function dropFocus() {
    Hyprland.dispatch("function() local p, w, a = hl.plugin and hl.plugin.liftoff, hl.get_active_window(), hl.get_active_workspace() "
      + "if p and p.no_focus and w and w.workspace and a and w.workspace.id > 0 and w.workspace.id ~= a.id then p.no_focus() end end")
  }
  // Going somewhere here must not take the pointer along: it stays where it is.
  function still(what) {
    Hyprland.dispatch("function() local at, no, ws = hl.get_cursor_pos(), hl.get_config(\"cursor.no_warps\"), hl.get_config(\"cursor.warp_on_change_workspace\") "
      + "local mr = hl.get_config(\"input.mouse_refocus\") hl.config({ input = { mouse_refocus = false }, cursor = { no_warps = true, warp_on_change_workspace = 0 } }) "
      + "pcall(function() " + what.map(function(w) { return "hl.dispatch(" + w + ") " }).join("") + "end) "
      + "hl.config({ input = { mouse_refocus = mr }, cursor = { no_warps = no, warp_on_change_workspace = ws } }) "
      + "local now = hl.get_cursor_pos() if at and now and (math.abs(at.x - now.x) > 1 or math.abs(at.y - now.y) > 1) then hl.dispatch(hl.dsp.cursor.move({ x = at.x, y = at.y })) end end")
  }
  function focusWindow(id) {
    var t = target(id)
    if (!t) return
    // Focus last: raising a window focuses whatever is under the pointer.
    still(["hl.dsp.window.alter_zorder({ mode = \"top\", " + t + " })", "hl.dsp.focus({ " + t + " })"])
  }
  // Alt + Tab is up to native/liftoff.lua. It has to know when what it called for is there,
  // when that went away again, and which window was picked in it.
  function here(turn) { answer("here(" + turn + ")") }
  function over(turn) { answer("over(" + turn + ")") }
  function land(turn, id) { if (target(id)) answer("land(" + turn + ", \"0x" + plain(id) + "\")") }
  function answer(what) {
    Hyprland.dispatch("function() local l = package.loaded.liftoff if type(l) == \"table\" and l.land then l." + what + " end end")
  }
  function focusWorkspace(n) {
    if (n > 0) still(["hl.dsp.focus({ workspace = \"" + Math.round(n) + "\" })"])
  }
  // Beside a certain tile there, if spot says which and on what side of it.
  function moveWindow(id, n, spot) {
    var t = target(id), move = "hl.dsp.window.move({ workspace = \"" + Math.round(n) + "\", follow = false, " + t + " })"
    if (!t || !(n > 0)) return
    if (!spot || !target(spot.onto)) { Hyprland.dispatch(move); return }
    Hyprland.dispatch("function() hl.dispatch(" + move + ") local p = hl.plugin and hl.plugin.liftoff "
      // Otherwise the tile is looked for by what is on the screen there, and
      // that can still be the window itself.
      + "local key = \"dwindle.use_active_for_splits\" local off = hl.get_config(key) == false "
      + "if off then hl.config({ dwindle = { use_active_for_splits = true } }) end "
      + "if p and p.place then pcall(p.place, \"" + plain(id) + "\", \"" + plain(spot.onto) + "\", \"" + spot.side + "\") end "
      + "if off then hl.config({ dwindle = { use_active_for_splits = false } }) end end")
  }
  // Omarchy keeps minimized windows on a special workspace, each tagged with the one it
  // came from. Its dock and bar go by both, so this leaves them as its own command does.
  // That command also goes to the window's workspace, which is not always this one.
  readonly property string tray: "special:minimized"
  function minimizeWindow(id) {
    if (!target(id)) return
    Hyprland.dispatch("function() local w = hl.get_window(\"address:0x" + plain(id) + "\") "
      + "local from = w and w.workspace and math.tointeger(tonumber(w.workspace.id)) if not from or from < 1 then return end "
      + "for _, tag in ipairs(w.tags or {}) do if tag:find(\"^omarchy%-minimized%-from%-\") then hl.dispatch(hl.dsp.window.tag({ tag = \"-\" .. tag, window = w })) end end "
      + "hl.dispatch(hl.dsp.window.tag({ tag = \"+omarchy-minimized-from-\" .. from, window = w })) "
      + "hl.dispatch(hl.dsp.window.move({ workspace = \"" + tray + "\", follow = false, window = w })) end")
  }
  // It is simply there again, as from the dock: the overview has shown it coming.
  function restoreWindow(id, n) {
    var t = target(id), animate = function(no) { return "hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"" + no + "\", " + t + " })" }
    if (!t || !(n > 0)) return
    still([animate("1"), "hl.dsp.window.move({ workspace = \"" + Math.round(n) + "\", follow = false, " + t + " })",
      "hl.dsp.window.alter_zorder({ mode = \"top\", " + t + " })", "hl.dsp.focus({ " + t + " })"])
    Hyprland.dispatch("function() hl.timer(function() if hl.get_window(\"address:0x" + plain(id) + "\") then hl.dispatch(" + animate("unset") + ") end end, "
      + "{ type = \"oneshot\", timeout = 400 }) end")
  }
  // Which halves of a tile a window can be given: "any", only those across its
  // "long" side, or none, without the native plugin or in another layout.
  property string places: ""
  function halves(n) {
    var w = Hyprland.workspaces.values.filter(function(w) { return w.id === n })[0], o = w && w.lastIpcObject
    return o && o.tiledLayout && o.tiledLayout !== "dwindle" ? "" : places
  }

  // The same for snap layouts. Where Omarchy floats every window there is none.
  function snaps(n) {
    return root.windows().some(function(t) {
      return workspaceOf(t) === n && (t.lastIpcObject.tags || []).some(function(tag) { return /^omarchy-floating-workspace\b/.test(tag) })
    }) ? "" : halves(n)
  }
  // Divides a workspace as a plan from lib/Snap.js says; the windows in away go to
  // another one. All of it is done by native/liftoff.lua.
  function arrange(n, area, plan, away, to) {
    var name = function(id) { return "\"0x" + plain(id) + "\"" }, list = function(l) { return "{ " + l.join(", ") + " }" }, f = plan.free
    if (!(n > 0) || !plan.all.concat(away).every(target)) return
    Hyprland.dispatch("function() local l = package.loaded.liftoff if type(l) == \"table\" and l.snap then l.snap({ "
      + "ws = " + Math.round(n) + ", w = " + area.w + ", h = " + area.h + ", all = " + list(plan.all.map(name)) + ", steps = "
      + list(plan.steps.map(function(s) { return list([name(s.id), name(s.onto), "\"" + s.side + "\"", s.keeps.toFixed(6)]) }))
      + ", left = " + f.l.toFixed(6) + ", top = " + f.t.toFixed(6) + ", right = " + f.r.toFixed(6) + ", bottom = " + f.b.toFixed(6)
      + ", away = " + list(away.map(name)) + ", to = " + Math.round(to || 0) + " }) end end")
  }

  // Two workspaces trade numbers, so everything on them stays just as it was
  // arranged. All in one go, by way of a number nothing uses. Or one takes a
  // number that is free.
  function swapWorkspaces(a, b) {
    if (!(a > 0) || !(b > 0) || a === b) return
    var spare = 9000, all = Hyprland.workspaces.values
    while (all.some(function(w) { return w.id === spare })) spare++
    var step = function(from, to) { return "hl.dispatch(hl.dsp.workspace.change_id({ workspace = \"" + Math.round(from) + "\", id = " + Math.round(to) + " })) " }
    var free = root.used().indexOf(b) === -1
    Hyprland.dispatch("function() " + (free ? step(a, b) : step(a, spare) + step(b, a) + step(spare, b)) + "end")
    // Room a snap layout keeps free goes by the number.
    Hyprland.dispatch("function() local l = package.loaded.liftoff if type(l) == \"table\" and l.check then l.check() end end")
  }
  function elsewhere(n) {
    var m = Hyprland.focusedMonitor
    return Hyprland.workspaces.values.some(function(w) { return w.id === n && w.monitor && m && w.monitor.name !== m.name })
  }

  // By what Hyprland says of each window: Quickshell can lose track of a workspace
  // that changed its number.
  function workspaceOf(t) { var o = t.lastIpcObject; return o && o.workspace ? o.workspace.id : 0 }
  function used() { return Hyprland.workspaces.values.map(function(w) { return w.id }).concat(root.windows().map(workspaceOf)) }
  // Renumbers workspaces to make room, then gives a window the new one.
  function insertWorkspace(moves, id, n) {
    var t = target(id)
    if (!t || !(n > 0)) return
    var s = moves.map(function(m) { return "hl.dispatch(hl.dsp.workspace.change_id({ workspace = \"" + Math.round(m[0]) + "\", id = " + Math.round(m[1]) + " })) " }).join("")
    Hyprland.dispatch("function() " + s + "hl.dispatch(hl.dsp.window.move({ workspace = \"" + Math.round(n) + "\", follow = false, " + t + " })) end")
  }

  // A window's picture stops before the window goes: asking Hyprland (0.57) for a
  // picture of one that closed a moment ago ends the connection, and with it the
  // whole shell. Stopped for a while after too, for one that is slow to close.
  property var parting: ({})
  // One that stays after all, and lost its picture meanwhile, may ask for another sooner.
  property var hushed: ({})
  property var leaving: []
  function part(ids) {
    var p = Object.assign({}, parting)
    ids.forEach(function(id) { p[id] = true })
    parting = p
    hushed = p
    leaving = leaving.concat(ids)
    partNow.restart()
    hushOver.restart()
    partOver.restart()
  }
  Timer {
    id: partNow
    interval: 50
    onTriggered: {
      var ids = root.leaving
      root.leaving = []
      ids.forEach(function(id) { var t = root.target(id); if (t) Hyprland.dispatch("hl.dsp.window.close({ " + t + " })") })
    }
  }
  Timer { id: hushOver; interval: 1500; onTriggered: root.hushed = ({}) }
  Timer { id: partOver; interval: 5000; onTriggered: root.parting = ({}) }
  function closeWindow(id) { part([id]) }
  // Asks every window there to close, the tabs hidden in a group too. One with
  // something unsaved may ask first, and stay.
  function clearWorkspace(n) {
    part(root.windows().filter(function(t) { return workspaceOf(t) === n }).map(function(t) { return String(t.address) }))
  }

  // Lets the native plugin claim swipes and Super + W while the overview is up. It forgets
  // after five seconds, so this is repeated for as long as that is true.
  function setOpen(open, snap) {
    var a = open === true && snap ? [snap.at.x + snap.area.x, snap.at.y + snap.area.y, snap.area.w, snap.area.h].map(Number) : [0, 0, 0, 0]
    Hyprland.dispatch("function() local p = hl.plugin and hl.plugin.liftoff; if p then p.set_open(" + (open === true) + ", " + a.join(", ") + ") end end")
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event.name)
      if (name === "openwindow") {
        // Quickshell can list a window before it is up, when Hyprland does not
        // yet: an answer still on its way must not count this one as gone.
        var id = root.plain(String(event.data).split(",")[0])
        delete root.gone[id]
        root.asked = root.asked.filter(function(a) { return a !== id })
      }
      if (name === "closewindow") { root.gone[root.plain(event.data)] = true; settle.restart() }
      if (name === "configreloaded") { scrollSpeed.running = true; scrollWay.running = true }
      if (name === "liftoffswipe") {
        var p = String(event.data).split(",")
        root.swipe(p[0], Number(p[1]) || 0, Number(p[2]) || 0)
        return
      }
      if (name === "workspacev2") root.went(parseInt(event.data) || 0)
      if (name === "activewindowv2") root.focused(String(event.data).replace(/^0x/, ""))
      if (name === "liftoffplaces") { root.places = String(event.data); return }
      if (name === "liftoffclear") { root.closeKey(); return }
      if (name === "liftoffmove") { root.moveKey(Number(event.data) || 0); return }
      if (name === "liftoffgrab") { root.grab(String(event.data) === "1"); return }
      if (name === "custom" && String(event.data) === "liftoffsnapped") { refreshSoon.restart(); return }
      if (name === "custom" && String(event.data).indexOf("liftoffswitch,") === 0) {
        var s = String(event.data).split(",")
        root.switching(Number(s[1]), s[2], s.slice(3).map(root.plain))
        return
      }
      if (/^(openwindow|closewindow|movewindowv2|changefloatingmode|fullscreen|workspacev2|focusedmonv2|changeworkspaceid|liftoffplaced|configreloaded)$/.test(name)) { refreshSoon.restart(); rest.restart() }
    }
  }
  Timer { id: rest; interval: 500; onTriggered: { root.sweep(); root.rested() } }
  Timer { id: refreshSoon; interval: 8; onTriggered: root.refresh() }

  Instantiator {
    model: root.watching ? Hyprland.toplevels : null
    delegate: Connections {
      required property var modelData
      target: modelData
      function onLastIpcObjectChanged() { settle.restart() }
      function onWorkspaceChanged() { settle.restart() }
      function onTitleChanged() { settle.restart() }
    }
    onObjectAdded: settle.restart()
    onObjectRemoved: settle.restart()
  }
  Timer { id: settle; interval: 0; onTriggered: if (root.watching) root.changed() }

  Process {
    running: true
    command: ["hyprctl", "-j", "getoption", "general:border_size"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { var n = JSON.parse(text).int; if (n >= 0 && n < 50) root.borderSize = n } catch (e) {}
      }
    }
  }

  // The grid should go along with the fingers, however slow scrolling is set.
  property real scrollFactor: 1
  Process {
    id: scrollSpeed
    running: true
    command: ["hyprctl", "-j", "getoption", "input:touchpad:scroll_factor"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { var n = JSON.parse(text).float; if (n >= 0.1 && n <= 5) root.scrollFactor = n } catch (e) {}
      }
    }
  }

  // Which way up is, for fingers.
  property bool naturalScroll: true
  Process {
    id: scrollWay
    running: true
    command: ["hyprctl", "-j", "getoption", "input:touchpad:natural_scroll"]
    stdout: StdioCollector { onStreamFinished: { try { root.naturalScroll = JSON.parse(text).bool === true } catch (e) {} } }
  }

  // hl.dsp.global("liftoff:toggle"), for a key or a plain gesture.
  GlobalShortcut {
    appid: "liftoff"
    name: "toggle"
    description: "Show or hide the window overview"
    onPressed: root.toggled()
  }

  Component.onCompleted: { refresh(); rest.start() }
}
