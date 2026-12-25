// Fathom: a depth-based Alt-Tab for Omarchy Quattro, here as part of Liftoff.
//
// Every window is placed on a z-axis by how long ago it last had focus: the
// window you used most recently is in front, older ones recede. Hold Alt, dive
// with Tab (or the arrows, or the wheel), release Alt to focus the window in
// front. Below the depth view, a map shows every workspace with its windows.
//
// Changed for Liftoff: native/liftoff.lua watches Alt and Tab, says which
// windows there are and in what order, and does all the switching. This shows
// them, and says which one was picked. So Fathom's own shortcuts, IPC, reports
// and requests to Hyprland are not here, nor its settings that would have to
// be known there too (show-scratchpads and open-on-single).

import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons as Commons // qmllint disable import
import "Recency.js" as Recency
import "Field.js" as Field

Item {
  id: root

  // The way to Hyprland (HyprDesktop.qml).
  property var desktop: null
  // The wallpaper as the overview shows it, so it is decoded only once.
  property url wallpaper
  property size wallpaperSize

  // The number native/liftoff.lua gave the turn this is about, and the windows
  // it named for it, the last used first.
  property real turn: 0
  property real listed: 0
  property var among: []

  property bool opened: false

  // Whether the field is drawn: only once Alt has been down for a moment, so a
  // quick Alt+Tab does not flash the overlay. The surface exists from the first
  // moment either way.
  property bool revealed: false
  // "hold": releasing Alt commits.
  // "browse": kept open with Space; Enter or a click commits.
  property string mode: "hold"
  property bool pinned: false

  // The field is frozen while open: entries keep their index. What is shown
  // is `order`, the entry indices that are neither closed nor filtered out.
  property var field: []
  // A mirror of the field for the view's Repeater, as a ListModel: rows are
  // updated in place (syncPlaneModel), so the plane delegates survive a
  // close and are reused at the next opening instead of being destroyed and
  // rebuilt. A row holds only its window's address; a plane reads its entry
  // from the field by index. (A ListModel copies an object role into a
  // variant map, with the toplevel as a pointer no QML guard follows.)
  readonly property ListModel planeModel: ListModel {}
  property var closed: ({})
  property string filterText: ""
  property var order: []
  property var slots: []
  property var groups: []
  property var monitorInfo: ({})
  property int selectedIndex: -1
  // The camera sits on the selection's slot and animates between slots.
  property real cameraSlot: 0
  property bool cameraAnimated: false
  property var targetScreen: null
  property real openedAtMs: 0
  property real wheelCarryY: 0
  property real wheelCarryX: 0

  readonly property var selectedEntry: selectedIndex >= 0 && selectedIndex < field.length ? field[selectedIndex] : null
  readonly property int selectedSlot: selectedIndex >= 0 && selectedIndex < slots.length ? slots[selectedIndex] : -1
  // The field's content item, for the tests.
  readonly property Item fieldView: surface.view

  Behavior on cameraSlot {
    enabled: root.cameraAnimated
    NumberAnimation { duration: Commons.Style.duration(220); easing.type: Easing.OutCubic }
  }

  RecencyTracker {
    id: recency

    onWindowClosed: address => {
      root.dropSnapshot(address)
      root.markClosed(address)
    }
  }

  // ------------------------------------------------------------ the field

  function screenForFocusedMonitor() {
    const name = Hyprland.focusedMonitor ? String(Hyprland.focusedMonitor.name || "") : ""
    const screens = Quickshell.screens
    for (let i = 0; i < screens.length; i++) {
      if (screens[i] && String(screens[i].name || "") === name) return screens[i]
    }
    return screens.length ? screens[0] : null
  }

  // Icons come from the desktop entry that matches the window's app id or
  // class, through Quickshell's own index (no process, no file of ours).
  property var iconCache: ({})

  function desktopEntryFor(appId, windowClass) {
    const candidates = [appId, windowClass]
    for (let i = 0; i < candidates.length; i++) {
      const name = String(candidates[i] || "")
      if (!name) continue
      try {
        const entry = DesktopEntries.heuristicLookup(name)
        if (entry) return entry
      } catch (error) {
        return null
      }
    }
    return null
  }

  function appInfo(appId, windowClass) {
    const key = String(appId || "") + "|" + String(windowClass || "")
    if (key in root.iconCache) return root.iconCache[key]
    const entry = root.desktopEntryFor(appId, windowClass)
    let icon = ""
    // Only the desktop entry's own Icon may be a file path; the app id and
    // class are the window's own choice (Field.themeIconName).
    const names = [entry ? String(entry.icon || "") : "", Field.themeIconName(appId), Field.themeIconName(windowClass)]
    for (let i = 0; i < names.length && !icon; i++) {
      if (!names[i]) continue
      if (names[i].charAt(0) === "/") icon = "file://" + names[i]
      else icon = String(Quickshell.iconPath(names[i], true) || "")
    }
    const info = { icon: icon, name: Field.appName(appId || windowClass, entry ? entry.name : "") }
    root.iconCache[key] = info
    return info
  }

  function monitorName(toplevel, ipc) {
    if (toplevel.monitor && toplevel.monitor.name) return String(toplevel.monitor.name)
    const monitors = Hyprland.monitors ? Hyprland.monitors.values : []
    for (let i = 0; i < monitors.length; i++) {
      if (monitors[i] && monitors[i].id === ipc.monitor) return String(monitors[i].name || "")
    }
    return ""
  }

  function collectCandidates() {
    const toplevels = root.desktop.windows()
    const candidates = []
    for (let i = 0; i < toplevels.length; i++) {
      const toplevel = toplevels[i]
      if (!toplevel) continue
      const ipc = toplevel.lastIpcObject || {}
      const workspace = toplevel.workspace
      const ipcWorkspace = ipc.workspace || {}
      const workspaceId = workspace ? Number(workspace.id) : Number(ipcWorkspace.id)
      const workspaceName = String((workspace ? workspace.name : ipcWorkspace.name) || "")
      const appId = String((toplevel.wayland && toplevel.wayland.appId) || ipc["class"] || "")
      const info = root.appInfo(appId, ipc["class"])
      const at = ipc.at || []
      const size = ipc.size || []
      const isSpecial = Field.isSpecialName(workspaceName)

      candidates.push({
        address: toplevel.address,
        toplevel: toplevel,
        hasHandle: !!toplevel.wayland,
        mapped: ipc.mapped,
        special: isSpecial,
        workspaceId: isFinite(workspaceId) ? workspaceId : null,
        workspaceName: workspaceName,
        monitorName: root.monitorName(toplevel, ipc),
        focusHistoryID: ipc.focusHistoryID,
        grouped: ipc.grouped || [],
        floating: ipc.floating === true,
        fullscreen: Number(ipc.fullscreen) > 0,
        geometry: at.length >= 2 && size.length >= 2
          ? { x: Number(at[0]), y: Number(at[1]), width: Number(size[0]), height: Number(size[1]) } : null,
        title: String(toplevel.title || ipc.title || ""),
        appId: appId,
        appName: info.name,
        icon: info.icon
      })
    }
    return candidates
  }

  // A window's position and size from Hyprland's latest client list, falling
  // back to the one read when the field opened. Bindings that call this
  // follow the list: it is refreshed on open and lands a moment later.
  function geometryOf(entry) {
    const ipc = entry && entry.toplevel ? entry.toplevel.lastIpcObject : null
    const at = ipc && ipc.at ? ipc.at : null
    const size = ipc && ipc.size ? ipc.size : null
    if (at && size && at.length >= 2 && size.length >= 2)
      return { x: Number(at[0]), y: Number(at[1]), width: Number(size[0]), height: Number(size[1]) }
    return entry ? entry.geometry : null
  }

  // One geometry read per window per refresh, shared by the map and the
  // planes; each reader binds to this array instead of calling geometryOf.
  readonly property var geometries: {
    const list = []
    for (let i = 0; i < root.field.length; i++) list.push(root.geometryOf(root.field[i]))
    return list
  }

  // Logical geometry of every monitor, for the map's minimaps.
  function collectMonitors() {
    const info = {}
    const monitors = Hyprland.monitors ? Hyprland.monitors.values : []
    for (let i = 0; i < monitors.length; i++) {
      const monitor = monitors[i]
      if (!monitor) continue
      const ipc = monitor.lastIpcObject || {}
      const scale = Number(monitor.scale || ipc.scale) > 0 ? Number(monitor.scale || ipc.scale) : 1
      let width = Number(monitor.width || ipc.width) / scale
      let height = Number(monitor.height || ipc.height) / scale
      if (Number(ipc.transform) % 2 === 1) {
        const swap = width
        width = height
        height = swap
      }
      info[String(monitor.name || "")] = {
        x: Number(monitor.x !== undefined ? monitor.x : ipc.x) || 0,
        y: Number(monitor.y !== undefined ? monitor.y : ipc.y) || 0,
        width: width > 0 ? width : 1920,
        height: height > 0 ? height : 1080,
        focused: !!monitor.focused
      }
    }
    return info
  }

  function visibleWorkspaces() {
    const list = []
    const monitors = Hyprland.monitors ? Hyprland.monitors.values : []
    for (let i = 0; i < monitors.length; i++) {
      const monitor = monitors[i]
      if (!monitor) continue
      const workspace = monitor.activeWorkspace
      let id = workspace ? Number(workspace.id) : NaN
      let name = workspace ? String(workspace.name || "") : ""
      if (!isFinite(id) && monitor.lastIpcObject && monitor.lastIpcObject.activeWorkspace) {
        id = Number(monitor.lastIpcObject.activeWorkspace.id)
        name = String(monitor.lastIpcObject.activeWorkspace.name || "")
      }
      if (isFinite(id)) list.push({ id: id, name: name || String(id), monitor: String(monitor.name || "") })
    }
    return list
  }

  function visibleWorkspaceIds() {
    const on = root.visibleWorkspaces()
    const ids = []
    for (let i = 0; i < on.length; i++) ids.push(on[i].id)
    return ids
  }

  function refreshOrder() {
    const previous = root.order
    const next = Field.visibleOrder(root.field, root.closed, root.filterText, true)
    root.order = next
    root.slots = Field.slotsFor(next, root.field.length)
    root.select(Field.reselect(next, root.selectedIndex, previous))
  }

  function select(index) {
    const valid = index >= 0 && index < root.slots.length && root.slots[index] >= 0
    root.selectedIndex = valid ? index : -1
    if (valid) root.cameraSlot = root.slots[index]
  }

  // ------------------------------------------------------------ snapshots

  // Hyprland renders a window for capture only while it lies within its
  // monitor's area; a scrolling layout parks windows beside the screen, and
  // those never deliver a frame. So each card keeps the last frame it saw
  // while the field was open, here, in memory only (never on disk), and shows
  // it, marked with its age, when a live frame does not come; the map shows
  // the same images as thumbnails. Bounded to
  // snapshotLimit windows, oldest dropped first; a window's snapshot goes
  // when the window closes. Each is grabbed inside a square of snapshotEdge
  // pixels (Layout.snapshotSize), whatever the window's shape.
  readonly property int snapshotLimit: 24
  readonly property int snapshotEdge: 640
  property var snapshots: ({})

  // A grab finishes later, in an event of its own, and by then its window
  // may have closed, or another window may have taken its address. So a grab
  // starts with a ticket naming the window it is of (the address and the
  // toplevel object), and its frame is kept only while the ticket still
  // stands: a close or a disappearance voids every ticket for that address,
  // and the toplevel now at the address must be the one the grab began with.
  // At most snapshotLimit tickets wait; an older one is void.
  property var snapshotTickets: []

  function snapshotTicket(address, toplevel) {
    const key = Recency.normalizeAddress(address)
    if (!key || !toplevel) return null
    const ticket = { key: key, toplevel: toplevel, valid: true }
    const waiting = root.snapshotTickets.filter(other => other.valid)
    while (waiting.length >= root.snapshotLimit) waiting.shift().valid = false
    waiting.push(ticket)
    root.snapshotTickets = waiting
    return ticket
  }

  function voidSnapshotTickets(key) {
    const tickets = root.snapshotTickets
    for (let i = 0; i < tickets.length; i++) if (tickets[i].key === key) tickets[i].valid = false
  }

  function toplevelAt(key) {
    const toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (let i = 0; i < toplevels.length; i++) {
      if (toplevels[i] && Recency.normalizeAddress(toplevels[i].address) === key) return toplevels[i]
    }
    return null
  }

  function keepSnapshot(ticket, result) {
    if (!ticket || !ticket.key) return false
    const stands = ticket.valid === true
    ticket.valid = false
    root.snapshotTickets = root.snapshotTickets.filter(other => other.valid)
    const key = ticket.key
    if (!stands || !result || !result.url || root.toplevelAt(key) !== ticket.toplevel) return false
    const next = Object.assign({}, root.snapshots)
    next[key] = { url: String(result.url), takenAt: Date.now(), result: result }
    const keys = Object.keys(next)
    if (keys.length > root.snapshotLimit) {
      keys.sort((a, b) => next[a].takenAt - next[b].takenAt)
      for (let i = 0; i < keys.length - root.snapshotLimit; i++) delete next[keys[i]]
    }
    root.snapshots = next
    return true
  }

  // A snapshot younger than this is not taken again: a grab reads the frame
  // back from the GPU, and doing that for every card on every Alt+Tab is waste.
  readonly property int snapshotFreshMs: 30000

  function wantsSnapshot(address) {
    const kept = root.snapshots[Recency.normalizeAddress(address)]
    return !kept || Date.now() - kept.takenAt > root.snapshotFreshMs
  }

  // Snapshots of windows that no longer exist go, even when the closewindow
  // event was missed: Hyprland reuses addresses.
  function sweepSnapshots() {
    const keys = Object.keys(root.snapshots)
    const tickets = root.snapshotTickets
    if (!keys.length && !tickets.length) return
    const present = {}
    const toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (let i = 0; i < toplevels.length; i++) {
      if (toplevels[i]) present[Recency.normalizeAddress(toplevels[i].address)] = true
    }
    for (let j = 0; j < keys.length; j++) if (!present[keys[j]]) root.dropSnapshot(keys[j])
    for (let k = 0; k < tickets.length; k++) if (!present[tickets[k].key]) tickets[k].valid = false
  }

  function dropSnapshot(address) {
    const key = Recency.normalizeAddress(address)
    if (!key) return
    root.voidSnapshotTickets(key)
    if (!(key in root.snapshots)) return
    const next = Object.assign({}, root.snapshots)
    delete next[key]
    root.snapshots = next
  }

  function markClosed(address) {
    const key = Recency.normalizeAddress(address)
    if (!root.opened || !key || root.closed[key]) return
    let known = false
    for (let i = 0; i < root.field.length; i++) if (root.field[i].address === key) known = true
    if (!known) return
    const next = Object.assign({}, root.closed)
    next[key] = true
    root.closed = next
    root.refreshOrder()
    // Nothing left to switch to.
    if (!root.order.length && !root.filterText) root.cancel()
  }

  function sweepClosed() {
    if (!root.opened) return
    const present = {}
    const toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (let i = 0; i < toplevels.length; i++) {
      if (toplevels[i]) present[Recency.normalizeAddress(toplevels[i].address)] = true
    }
    for (let j = 0; j < root.field.length; j++) {
      if (!present[root.field[j].address]) root.markClosed(root.field[j].address)
    }
  }

  // The windows native/liftoff.lua named, in its order. That is Hyprland's own
  // of when each was used, with the minimized ones at the end, and the same one
  // a quick tap goes by. When exactly it was, only the tracker knows.
  function currentField(now) {
    const place = {}
    for (let i = 0; i < root.among.length; i++) place[Recency.normalizeAddress(root.among[i])] = i
    const candidates = root.collectCandidates().filter(candidate => Recency.normalizeAddress(candidate.address) in place)
    const fallbackActive = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : ""
    const entries = Recency.buildField(candidates, recency.recencyState, now, fallbackActive)
    const visible = root.visibleWorkspaceIds()
    entries.sort((a, b) => place[a.address] - place[b.address])
    entries.forEach((entry, index) => {
      entry.index = index
      entry.minimized = entry.workspaceName === root.desktop.tray
      // From an empty workspace nothing has the focus, though the tracker knows
      // only of the last one that had.
      if (entry.active && (entry.minimized || (!entry.special && visible.indexOf(entry.workspaceId) === -1))) entry.active = false
    })
    return entries
  }

  // What native/liftoff.lua says, and to which turn it belongs. See there.
  function told(turn, what, windows) {
    if (what === "list") {
      root.among = root.listed === turn ? root.among.concat(windows) : windows
      root.listed = turn
    } else if (what === "ready") {
      root.dismiss()
      root.turn = turn
      root.openField(windows[0])
    } else if (what === "join") {
      if (root.opened) {
        root.turn = turn
        root.desktop.here(turn)
      } else root.desktop.over(turn)
    } else if (turn === root.turn && root.opened) {
      if (what === "show") root.show(windows[0])
      else if (what === "next") root.chordStep(1)
      else if (what === "prev") root.chordStep(-1)
      else if (what === "go") root.altReleased()
      else if (what === "tap") root.dismiss()
    }
  }

  // Tab was pressed: everything but showing it, so that this is quick if Alt
  // stays down.
  function openField(address) {
    if (root.listed !== root.turn) root.among = []

    // Fresh geometry for lastIpcObject; the view binds to it and updates when
    // the reply lands, so opening does not wait for it.
    root.desktop.refresh()

    // Windows the tracker has not seen yet get their seed from the data
    // Quickshell already holds.
    recency.seedFromToplevels()

    const now = Date.now()
    const entries = root.currentField(now)
    if (entries.length) root.showField(entries, address, now)
  }

  function indexOf(address) {
    const key = Recency.normalizeAddress(address)
    for (let i = 0; i < root.field.length; i++) if (root.field[i].address === key) return i
    return 0
  }

  // Alt is still down. Tab may have been pressed again since.
  function show(address) {
    root.select(Field.reselect(root.order, root.indexOf(address), root.order))
    root.cameraAnimated = true
    root.revealed = true
    watchdog.restart()
    root.desktop.here(root.turn)
  }

  // Brings the Repeater's mirror of the field up to date row by row: a row
  // whose address is unchanged is left alone, so the view keeps the delegate
  // it already has.
  function syncPlaneModel(entries) {
    const list = entries || []
    while (root.planeModel.count > list.length) root.planeModel.remove(root.planeModel.count - 1)
    for (let i = 0; i < list.length; i++) {
      const address = String(list[i].address)
      if (i >= root.planeModel.count) root.planeModel.append({ address: address })
      else if (root.planeModel.get(i).address !== address) root.planeModel.setProperty(i, "address", address)
    }
  }

  function showField(entries, address, now) {
    root.cameraAnimated = false
    root.targetScreen = root.screenForFocusedMonitor()
    root.mode = "hold"
    root.pinned = false
    root.filterText = ""
    root.closed = ({})
    root.wheelCarryX = 0
    root.wheelCarryY = 0
    root.field = entries
    root.syncPlaneModel(entries)
    root.monitorInfo = root.collectMonitors()
    root.groups = Field.workspaceGroups(entries, root.visibleWorkspaces(), root.visibleWorkspaceIds())
    root.order = Field.visibleOrder(entries, root.closed, "", true)
    root.slots = Field.slotsFor(root.order, entries.length)
    root.select(root.indexOf(address))
    root.openedAtMs = now
    root.revealed = false
    root.opened = true
  }

  // Tab and Shift+Tab: one window deeper or shallower, wrapping at the ends.
  function step(delta) {
    if (!root.opened || !root.order.length) return false
    root.select(Field.step(root.order, root.selectedIndex, delta, true))
    root.noteInput()
    return true
  }

  // Arrows, paging and the wheel: the same, stopping at the ends.
  function move(delta) {
    if (!root.opened || !root.order.length) return false
    root.select(Field.step(root.order, root.selectedIndex, delta, false))
    root.noteInput()
    return true
  }

  function jumpTo(index) {
    if (!root.opened || index < 0) return false
    root.select(index)
    root.noteInput()
    return true
  }

  // Left and right: the most recent window of the neighboring workspace.
  function workspaceStep(direction) {
    if (!root.opened || !root.order.length) return false
    return root.jumpTo(Field.neighborWorkspace(root.groups, root.order, root.selectedIndex, direction))
  }

  function workspaceJump(number) {
    if (!root.opened) return false
    const index = Field.workspaceByNumber(root.groups, root.order, number)
    return index >= 0 ? root.jumpTo(index) : false
  }

  function setFilter(text) {
    if (!root.opened) return false
    const value = String(text || "").replace(/^\s+/, "")
    if (value === root.filterText) return true
    root.filterText = value
    root.refreshOrder()
    // A new query starts at its best (most recent) match.
    if (root.order.length) root.select(root.order[0])
    root.noteInput()
    return true
  }

  // Space while holding Alt: keep the field open after Alt is released.
  function pin() {
    if (!root.opened) return false
    root.pinned = true
    root.mode = "browse"
    watchdog.stop()
    return true
  }

  // A step of the Alt chord. The watchdog runs on from here, not only by the
  // step: a filter that matches nothing makes that a no-op, and hold mode must
  // never run unwatched.
  function chordStep(delta) {
    root.noteInput()
    return root.step(delta)
  }

  function altReleased() {
    if (!root.opened || root.mode !== "hold") return
    if (root.selectedEntry) root.commit()
    else root.cancel()
  }

  // Any input while holding counts as activity for the watchdog.
  function noteInput() {
    if (root.opened && root.mode === "hold") watchdog.restart()
  }

  function selectAndCommit(index) {
    if (!root.opened || index < 0 || index >= root.field.length || root.slots[index] < 0) return
    root.selectedIndex = index
    // Deferred: committing clears the field, which destroys the plane whose
    // click handler is still running.
    Qt.callLater(root.commit)
  }

  // Keys delivered to the overlay. Returns whether the key was used.
  function handleKey(key, modifiers, text) {
    if (!root.opened) return false
    const shift = (modifiers & Qt.ShiftModifier) !== 0
    const control = (modifiers & Qt.ControlModifier) !== 0
    switch (key) {
    case Qt.Key_Tab: return root.step(shift ? -1 : 1) || true
    case Qt.Key_Backtab: return root.step(-1) || true
    case Qt.Key_Down: return root.move(1) || true
    case Qt.Key_Up: return root.move(-1) || true
    case Qt.Key_Right: return root.workspaceStep(1) || true
    case Qt.Key_Left: return root.workspaceStep(-1) || true
    case Qt.Key_PageDown: return root.move(5) || true
    case Qt.Key_PageUp: return root.move(-5) || true
    case Qt.Key_Home: return root.jumpTo(Field.first(root.order)) || true
    case Qt.Key_End: return root.jumpTo(Field.last(root.order)) || true
    case Qt.Key_Return:
    case Qt.Key_Enter:
      if (root.selectedEntry) root.commit()
      return true
    case Qt.Key_Escape:
      if (root.filterText) root.setFilter("")
      else root.cancel()
      return true
    case Qt.Key_Backspace:
      root.setFilter(control ? "" : root.filterText.slice(0, -1))
      return true
    case Qt.Key_Space:
      // Between filter words it is a space; otherwise, while holding, it
      // keeps the field open.
      if (root.filterText) root.setFilter(root.filterText + " ")
      else if (root.mode === "hold") root.pin()
      return true
    }
    if (control) return false
    const typed = Field.typedCharacter(key, shift, text)
    if (!typed) return false
    // Digits pick a workspace until a filter is being typed.
    if (!root.filterText && typed >= "1" && typed <= "9") {
      root.workspaceJump(Number(typed))
      return true
    }
    return root.setFilter(root.filterText + typed)
  }

  // Wheel and touchpad: vertical dives (down is deeper), horizontal moves
  // between workspaces. Remainders carry over so slow scrolls add up.
  function wheel(angleY, pixelY, angleX, pixelX) {
    if (!root.opened) return false
    const vertical = Field.wheelSteps(root.wheelCarryY, angleY, pixelY)
    root.wheelCarryY = vertical.rest
    if (vertical.steps) root.move(vertical.steps)
    const horizontal = Field.wheelSteps(root.wheelCarryX, angleX, pixelX)
    root.wheelCarryX = horizontal.rest
    // A fast swipe can be several workspaces at once, like several windows above.
    for (let i = 0; i < Math.abs(horizontal.steps); i++) root.workspaceStep(horizontal.steps)
    root.noteInput()
    return true
  }

  function commit() {
    if (!root.opened || !root.selectedEntry) return false
    const address = root.selectedEntry.address
    root.dismiss()
    root.desktop.land(root.turn, address)
    return true
  }

  function cancel() {
    if (!root.opened) return false
    root.dismiss()
    root.desktop.over(root.turn)
    return true
  }

  function dismiss() {
    watchdog.stop()
    root.opened = false
    root.revealed = false
    root.cameraAnimated = false
    root.field = []
    root.order = []
    root.slots = []
    root.groups = []
    root.closed = ({})
    root.filterText = ""
    root.selectedIndex = -1
  }

  // A card says that its first frame is there.
  function noteFirstContent() {}

  // ------------------------------------------------------------ timers

  // If an Alt release is ever missed the field would stay up for good; after
  // 15 seconds without input in hold mode it closes without focusing.
  Timer {
    id: watchdog

    objectName: "watchdog"
    interval: 15000
    onTriggered: root.cancel()
  }

  // Called for, and then nothing more, as when Hyprland reads its config again
  // at that very moment: no reason to keep the pictures running.
  Timer {
    interval: 1000
    running: root.opened && !root.revealed
    onTriggered: root.dismiss()
  }

  // A window that closes while the field is open leaves it at once.
  Connections {
    target: Hyprland.toplevels && typeof Hyprland.toplevels.valuesChanged === "function" ? Hyprland.toplevels : null
    ignoreUnknownSignals: true

    function onValuesChanged() {
      root.sweepClosed()
      root.sweepSnapshots()
    }
  }

  Connections {
    target: Hyprland
    ignoreUnknownSignals: true

    function onToplevelsChanged() {
      root.sweepClosed()
      root.sweepSnapshots()
    }
  }

  // Newly installed apps bring icons of their own.
  Connections {
    target: DesktopEntries.applications && typeof DesktopEntries.applications.valuesChanged === "function"
      ? DesktopEntries.applications : null
    ignoreUnknownSignals: true

    function onValuesChanged() {
      root.iconCache = ({})
    }
  }

  // ------------------------------------------------------------ surface

  FieldSurface {
    id: surface

    controller: root
  }
}
