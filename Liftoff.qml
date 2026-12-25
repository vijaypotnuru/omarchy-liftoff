import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "lib/Layout.js" as Layout
import "lib/Motion.js" as Motion
import "lib/Snap.js" as Snap
import "fathom/src" as Fathom

// p runs from 0, the desktop, to 1, the overview. Fingers or a spring move it,
// and Layout says where everything is for any p. When something else changes
// (another view, a window moved), each item keeps the difference between where
// it was and where it now belongs as an offset that springs to nothing. So
// everything can be interrupted, and nothing ever jumps.
Item {
  id: root

  property var shell: null
  property var desktop: hypr.item
  readonly property bool opened: target === 1

  // ---- state
  property var snap: null       // what the desktop looked like, from desktop.snapshot()
  property int cur: 1           // the workspace we would land on
  property int look: 1          // the one shown large in the strip view
  property bool shown: false    // the window is mapped
  property bool revealed: false // its first pictures are in, so it may be seen
  property real p: 0
  property real vel: 0
  property int target: 0
  property string sel: ""
  property bool ring: false     // show the selection: only once it has been used
  property string query: ""
  property string pressed: ""
  property var held: null       // the window being dragged
  property bool prefsOpen: false

  property var raw: ({})
  property var disp: ({})
  property var off: ({})        // item -> its offset and that offset's speed
  property var ringOff: null
  property var titles: ({})
  readonly property var wins: snap ? snap.wins : []
  readonly property var ids: snap ? snap.ids : []
  // Never quite zero, so names and icons load with that first drawing, not
  // halfway up.
  readonly property real labels: Math.max(0.002, Math.min(1, (p - 0.6) / 0.4) * plain)
  property real plain: assist ? 0 : 1 // none of it while the rest of a snap layout is filled
  Behavior on plain { NumberAnimation { duration: Style.duration(110); easing.type: Easing.OutCubic } }
  readonly property int big: prefs.view === "strip" ? look : cur

  readonly property var keys: ["x", "y", "k", "nw", "nh", "o"]
  readonly property bool still: Style.duration(100) === 0 // animations are off
  property real openW: 17 // a flick opens a little quicker, see aim()
  property real closeW: 32 // going to a window is quicker, see land()

  // ---- preferences
  FileView {
    id: prefsFile
    path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/omarchy/liftoff.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onAdapterUpdated: writeAdapter()
    JsonAdapter {
      id: stored
      property string view: "grid"
      property string swipe: "follow"
      property string travel: "medium"
      property string names: "show"
    }
  }
  // Hand-edited values that mean nothing fall back to the default.
  readonly property var prefs: ({
    view: ["grid", "strip", "spread"].indexOf(stored.view) !== -1 ? stored.view : "grid",
    swipe: stored.swipe === "snap" ? "snap" : "follow",
    travel: Motion.TRAVEL[stored.travel] ? stored.travel : "medium",
    names: stored.names === "hide" ? "hide" : "show"
  })
  function choose(key, value) {
    if (key === "view") rebase(function() { stored.view = value; look = cur; pan = middle(cur); panStop() })
    else stored[key] = value
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Loader {
    id: hypr
    active: root.desktop === null || root.desktop === hypr.item
    source: "HyprDesktop.qml"
  }

  // ---- what is on the desktop
  function names() { titles = Layout.names(wins) }
  function win(id) { for (var i = 0; i < wins.length; i++) if (wins[i].id === id) return wins[i]; return null }
  function on(ws) { return wins.filter(function(w) { return w.ws === ws }) }
  function hit(w) { return query === "" || (titles[w.id] + " " + w.title + " " + w.cls).toLowerCase().indexOf(query) !== -1 }
  function favourite(ws) {
    var l = on(ws).sort(function(a, b) { return a.order - b.order })
    return l.length ? l[0].id : ""
  }

  function follow() {
    if (!shown || !desktop) return
    var s = desktop.snapshot()
    if (!s || (snap && s.monitor !== snap.monitor)) return
    if (swapped) {
      if (s.wins.some(function(w) { return swapped[w.id] && swapped[w.id] !== w.ws })) return // not come through yet
      swapped = null
      swapGiveUp.stop()
    }
    if (going && target === 0 && s.cur !== going.ws && (s.cur === going.from || sent[s.cur])) goAgain()
    // Until it is dropped, a held window stays where it was picked up.
    var from = {}
    if (dropped) {
      var w = null
      for (var i = 0; i < s.wins.length; i++) if (s.wins[i].id === dropped.id) w = s.wins[i]
      var o = dropped.was
      if (w && (w.ws !== dropped.ws || (o && w.x === o.x && w.y === o.y && w.w === o.w && w.h === o.h))) return // the move has not come through yet
      if (w) from["w" + w.id] = dropped.at
      dropped = null
      dropGiveUp.stop()
    }
    // Mid-landing the real workspace is already the new one; otherwise it only
    // changes under us if a shortcut did it, and then we follow.
    rebase(function() {
      if (s.ids.indexOf(cur) === -1) { s.ids.push(cur); s.ids.sort(function(a, b) { return a - b }) }
      if (target === 1 && s.cur !== snap.cur) { cur = s.cur; look = s.cur }
      snap = s
      if (ids.indexOf(look) === -1) look = cur
      if (sel && !win(sel)) sel = favourite(look)
      names()
    }, from)
    if (closing && !win(closing)) closing = ""
    flingOver()
    if (assist) tend()
  }
  Connections {
    target: root.desktop
    ignoreUnknownSignals: true
    function onChanged() { root.follow() }
    function onToggled() { root.toggle() }
    function onRested() { root.prepare() }
    function onWent(n) { root.went(n) }
    function onCloseKey() { root.closeOne() }
    function onMoveKey(slot) { root.sendOne(slot) }
    function onFocused(id) { root.keep(id) }
    function onSwitching(turn, what, windows) { root.switching(turn, what, windows) }
    function onGrab(down) { if (!down) root.lift(pointer.mouseX, pointer.mouseY); else if (pointer.containsMouse) root.press(pointer.mouseX, pointer.mouseY) }
    function onSwipe(kind, a, b) {
      if (kind === "begin") root.swipeBegin()
      else if (kind === "update") root.swipeMove(a, b)
      else if (kind === "end") root.swipeEnd(a !== 0)
    }
  }

  // ---- geometry
  function layout(at, wins) { return Layout.compute({ view: prefs.view, p: at, cur: cur, look: look, area: snap.area, ids: ids, wins: wins, pan: pan }) }

  // ---- the grid, when it is wider than the screen: scrolled sideways, along with two fingers. Let go, and it goes to the next column
  property real pan: 0
  property real panVel: 0      // px per second
  property real panStamp: 0
  property bool panHeld: false // fingers are on it
  property var panGoal: null   // where it is going by itself
  property real notches: 0     // of a mouse wheel, until there is a whole one
  function panStop() { panVel = 0; panHeld = false; panGoal = null }
  readonly property bool wide: prefs.view === "grid" && snap !== null
  function gridOf() { return Layout.grid(snap.area, ids.length, Layout.row(snap.area, wins).room) }
  function middle(ws) {
    if (!snap) return 0
    var R = gridOf()
    return Math.max(0, Math.min(R.max, Layout.spot(R, Math.max(0, ids.indexOf(ws))).c * R.step + R.w / 2 - R.view / 2))
  }
  // Brings a workspace chosen with the keyboard into sight.
  function reveal(ws) {
    if (!wide || assist || ids.indexOf(ws) === -1) return
    var R = gridOf(), x = Layout.spot(R, Math.max(0, ids.indexOf(ws))).c * R.step
    if (x < pan || x + R.w > pan + R.view) { panStop(); rebase(function() { pan = Math.max(0, Math.min(R.max, x < pan ? x : x + R.w - R.view)) }) }
  }
  function scroll(dx, dy, fingers) {
    if (!wide || assist || target !== 1 || swiping || prefsOpen) return
    var R = gridOf(), by = -(Math.abs(dx) >= Math.abs(dy) ? dx : dy), now = Date.now()
    if (!by || !R.max) return
    if (!fingers) {
      // A notch of a wheel is a column. Fine wheels send parts of one.
      if (now - panStamp > 300 || notches * by < 0) notches = 0
      panStamp = now; notches += by
      if (Math.abs(notches) < 120) return
      var from = panGoal === null ? pan : panGoal
      panHeld = false; panGoal = Motion.stop(Layout.stops(R), from, Math.sign(notches) * 400, 0); notches %= 120
      tick.start(); return
    }
    // As far as the swipe up takes, one column.
    var edge = (pan < 0 && by < 0) || (pan > R.max && by > 0)
    if (!edge) by *= Math.max(1, R.step / travel)
    panHeld = true; panGoal = null
    var dt = Math.max(6, Math.min(40, now - panStamp)) / 1000
    panVel = now - panStamp > 80 ? by / 0.016 * 0.5 : panVel + (by / dt - panVel) * 0.4
    panStamp = now
    // The ends give a little, and pull back.
    if (edge) by *= 0.35
    pan += by
    if (held && held.moved) retarget(held, held.x, held.y)
    compose()
    tick.start()
  }
  function panLetGo(v) {
    if (!panHeld) return
    var R = gridOf()
    panHeld = false
    panGoal = Motion.stop(Layout.stops(R), pan, v, 0.12)
    panVel = Motion.landing(v, panGoal - pan, 28)
    tick.start()
  }
  function panStep(dt) {
    if (!wide) return false
    var R = gridOf(), end = Math.max(0, Math.min(R.max, pan))
    if (held && held.moved && R.max) {
      // Holding something at the edge scrolls on.
      var l = held.x - snap.area.x, r = snap.area.x + snap.area.w - held.x, near = 80
      var push = l < near ? -(near - Math.max(0, l)) / near : r < near ? (near - Math.max(0, r)) / near : 0
      panStop()
      if (!push || (push < 0 && pan <= 0) || (push > 0 && pan >= R.max)) return false
      pan = Math.max(0, Math.min(R.max, pan + push * 1500 * dt))
      retarget(held, held.x, held.y)
      return true
    }
    // Fingers that rest do not say so.
    if (panHeld && Date.now() - panStamp > 140) panLetGo(0)
    if (panHeld) return true
    if (panGoal === null) { if (end === pan) return false; panGoal = end }
    var goal = Math.max(0, Math.min(R.max, panGoal)), s = still ? [0, 0] : Motion.spring(pan - goal, panVel, 28, dt)
    pan = goal + s[0]; panVel = s[1]
    if (Math.abs(s[0]) > 0.3 || Math.abs(panVel) > 5) return true
    pan = goal; panStop()
    return false
  }

  function place(at) {
    var out = layout(at, wins)
    if (assist) return stage(out)
    var q = risen ? out["p" + risen] : null
    if (q) {
      // Towards you by a few px, whatever its size.
      var z = 1 + 7 / Math.max(120, q.nw * q.k), mx = q.x + q.nw * q.k / 2, my = q.y + q.nh * q.k / 2
      var up = function(o) { o.x = mx + (o.x - mx) * z; o.y = my + (o.y - my) * z - 2; o.k *= z }
      on(risen).forEach(function(w) { if (out["w" + w.id]) up(out["w" + w.id]) })
      up(q)
    }
    part(out)
    return out
  }
  // Where each workspace is in reading order; in the strip the large one counts
  // where its gap is.
  function slots(out) {
    return ids.map(function(n) {
      var r = prefs.view === "strip" && n === look ? out.ghost : out["p" + n]
      return { x: r.x, y: r.y, w: r.nw * r.k, h: r.nh * r.k }
    })
  }
  // A window held between two workspaces: they move apart, and a slot opens for
  // the new one. gap is { at: place in the order, by: the neighbour, after }.
  property var gap: null
  property var slotWas: null
  function part(out) {
    out.slot = slotWas ? Object.assign({}, slotWas, { o: 0 }) : { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }
    if (!gap || gap.at === ids.length) return // at the end there is the + already
    var R = slots(out), n = R[gap.by], strip = prefs.view === "strip", g = strip ? 16 : 26, w = strip ? 62 : 84, edge = gap.after ? n.x + n.w : n.x
    var x = Math.max(snap.area.x + 8, Math.min(snap.area.x + snap.area.w - w - 8, edge + (gap.after ? g : -g) / 2 - w / 2))
    var right = Infinity, left = -Infinity, row = function(r) { return Math.abs(r.y - n.y) < 4 }
    R.forEach(function(r) { if (row(r)) { if (r.x >= edge - 1) right = Math.min(right, r.x); else left = Math.max(left, r.x + r.w) } })
    var dr = Math.max(0, x + w + 8 - right), dl = Math.min(0, x - 8 - left)
    ids.forEach(function(id, i) {
      if (!row(R[i])) return
      var d = R[i].x >= edge - 1 ? dr : dl
      if (prefs.view === "strip" && id === look) { out.ghost.x += d; return }
      out["p" + id].x += d
      on(id).forEach(function(v) { out["w" + v.id].x += d })
    })
    if (row({ y: out.plus.y }) && out.plus.x >= edge) out.plus.x += dr
    out.slot = { x: x, y: n.y, k: 1, nw: w, nh: n.h, o: 1 }
  }
  function openGap(to) {
    var same = to && gap ? to.at === gap.at && to.by === gap.by : !to && !gap
    if (same) return
    if (gap) slotWas = place(p).slot
    var from = {}
    if (to) {
      var keep = gap
      gap = to
      var s = place(p).slot
      gap = keep
      from.slot = { x: s.x + s.nw / 2, y: s.y, k: 1, nw: 0, nh: s.nh, o: 0 }
    }
    rebase(function() { gap = to }, from)
    for (var k in off) off[k].pace = 42
  }
  // Which workspace a held window is over, or else the gap it would open. Asked of
  // the layout before anything moved apart, or the answer would chase itself.
  function aimAt(x, y, own) {
    var out = layout(p, on(Layout.DOWN)), R = slots(out), n = -1
    if (prefs.view === "strip") { var b = out["p" + look]; if (inside({ x: b.x, y: b.y - headH, w: b.nw * b.k, h: b.nh * b.k + headH }, x, y)) return { over: look } }
    var end = { over: -1, gap: { at: ids.length, by: ids.length - 1, after: true } }, q = out.plus
    if (q.o && inside({ x: q.x, y: q.y - headH, w: q.nw, h: q.nh + headH }, x, y)) return end
    for (var i = 0; i < R.length; i++) {
      var r = R[i], e = ids[i] === own ? 0 : Math.min(18, r.w * 0.1)
      if (y < r.y - headH || y > r.y + r.h) continue
      if (x >= r.x + e && x <= r.x + r.w - e) return { over: ids[i] }
      if (n < 0 || x > r.x + r.w / 2) n = i
    }
    if (n < 0) return end
    var after = x > R[n].x + R[n].w / 2
    if (after && x > R[n].x + R[n].w + 60) return end // that is no longer between anything
    if (after) {
      // Beside a new column the next one along is not the next in number: go by
      // the one to the right, so it ends up where the gap opened.
      var next = -1
      for (var j = 0; j < R.length; j++) if (Math.abs(R[j].y - R[n].y) < 4 && R[j].x > R[n].x && (next < 0 || R[j].x < R[next].x)) next = j
      if (next > n + 1) { n = next; after = false }
      else if (next < 0 && q.o && Math.abs(q.y - R[n].y) < 4) return end
    }
    return { over: -1, gap: { at: after ? n + 1 : n, by: n, after: after } }
  }
  // What dropping there would do. Nothing, for a window already alone right there.
  function roomFor(h, g) {
    var i = ids.indexOf(h.from)
    if (i !== -1 && h.from !== cur && on(h.from).length === 1 && (g.at === i || g.at === i + 1)) return null
    var plan = Layout.insert(desktop.used().concat(ids), g.at ? ids[g.at - 1] : 0, g.at < ids.length ? ids[g.at] : Infinity, cur)
    return plan && plan.moves.every(function(m) { return ids.indexOf(m[0]) !== -1 }) ? plan : null
  }
  function slope(a) {
    if (vel === 0 || still) return {}
    var b = place(p + vel * 0.001), v = {}
    for (var k in a) if (b[k]) { v[k] = {}; for (var i = 0; i < keys.length; i++) v[k][keys[i]] = (b[k][keys[i]] - a[k][keys[i]]) / 0.001 }
    return v
  }
  // Change anything, and every item carries on from where it is at the speed it had.
  function rebase(change, from) {
    if (!snap || !shown) { change(); return }
    var before = disp, va = slope(place(p)), old = off, next = {}
    change()
    raw = place(p)
    var vb = slope(raw)
    for (var k in raw) {
      var given = from && from[k], o = given || before[k]
      if (!o || still || (raw[k].o === 0 && o.o === 0)) continue
      var q = { v: {} }
      for (var i = 0; i < keys.length; i++) {
        var a = keys[i]
        q[a] = o[a] - raw[k][a]
        q.v[a] = (given ? (given.v && given.v[a]) || 0 : (old[k] ? old[k].v[a] : 0) + (va[k] ? va[k][a] : 0)) - (vb[k] ? vb[k][a] : 0)
      }
      next[k] = q
    }
    off = next
    compose()
    tick.start()
  }
  function compose() {
    if (!snap) return
    raw = place(p)
    var d = {}
    for (var k in raw) {
      var r = raw[k], f = off[k]
      d[k] = f ? { x: r.x + f.x, y: r.y + f.y, k: r.k + f.k, nw: r.nw + f.nw, nh: r.nh + f.nh, o: Math.max(0, Math.min(1, r.o + f.o)) } : r
    }
    if (held && held.moved && held.ws) {
      var spot = heldAt(held), at = d["p" + held.ws] = { x: spot.x, y: spot.y, k: held.k, nw: held.nw, nh: held.nh, o: 1 }
      on(held.ws).forEach(function(w) { d["w" + w.id] = { x: at.x + w.x * at.k, y: at.y + w.y * at.k, k: at.k, nw: w.w, nh: w.h, o: 1 } })
    }
    else if (held && held.moved) { var free = heldAt(held); d["w" + held.id] = { x: free.x, y: free.y, k: held.k, nw: held.nw, nh: held.nh, o: 1 } }
    else if (dropped) d["w" + dropped.id] = dropped.at
    if (flung && d["p" + flung.ws]) {
      var lift = function(k) { if (d[k]) d[k] = Object.assign({}, d[k], { y: d[k].y + flung.y, o: d[k].o * Math.max(0, Math.min(1, 1.3 + 1.3 * flung.y / flung.h)) }) }
      lift("p" + flung.ws)
      on(flung.ws).forEach(function(w) { lift("w" + w.id) })
    }
    disp = d
  }
  function box(k) { var d = disp[k]; return d ? { x: d.x, y: d.y, w: d.nw * d.k, h: d.nh * d.k, o: d.o } : { x: 0, y: 0, w: 0, h: 0, o: 0 } }

  FrameAnimation {
    id: tick
    running: false
    onTriggered: {
      if (root.timing && root.onScreen) { root.frames++; if (frameTime > 0.025) root.slow++; root.worst = Math.max(root.worst, frameTime) }
      root.step(Math.max(0.001, Math.min(0.034, frameTime)))
    }
  }
  // The first drawing of every window is the slowest frame there is. It looks
  // exactly like the desktop, so nothing moves until it is on the screen.
  // Fingers do not wait, so a swipe then glides from the desktop to where they
  // have got to: `lag` is what is still missing.
  property int drawn: 0
  readonly property bool onScreen: drawn >= 2
  property real lag: 0
  property real lagVel: 0
  function step(dt) {
    var busy = false, s
    if (!onScreen) {
      if (revealed && panel.contentRevealed) drawn++
      if (!onScreen && (swiping || target === 1)) return
      if (swiping) { lag = p - Motion.rubber(pull); lagVel = 0 }
      mark("moving")
    }
    if (swiping) {
      if (lag !== 0) {
        s = still ? [0, 0] : Motion.spring(lag, lagVel, 22, dt)
        lag = s[0]; lagVel = s[1]
        if (Math.abs(lag) > 0.0005 || Math.abs(lagVel) > 0.005) busy = true
        else lag = lagVel = 0
        p = Math.max(0, Motion.rubber(pull) + lag)
      }
    } else {
      if (still) { p = target; vel = 0 }
      else {
        s = Motion.spring(p - target, vel, target ? openW : closeW, dt)
        if (Math.abs(s[0]) > 0.0004 || Math.abs(s[1]) > 0.004) { p = target + s[0]; vel = s[1]; busy = true }
        else { p = target; vel = 0 }
      }
    }
    if (target === 1 && panStep(dt)) busy = true
    if (flingStep(dt)) busy = true
    for (var k in off) {
      var f = off[k], alive = false
      for (var i = 0; i < keys.length; i++) {
        var a = keys[i], eps = a === "k" || a === "o" ? 0.0004 : 0.12
        s = Motion.spring(f[a], f.v[a], f.pace || 32, dt)
        f[a] = s[0]; f.v[a] = s[1]
        if (Math.abs(s[0]) > eps || Math.abs(s[1]) > eps * 20) alive = true
      }
      if (alive) busy = true
      else delete off[k]
    }
    if (held && held.moved) {
      s = Motion.spring(held.k - held.want, held.vk, 38, dt)
      held.k = held.want + s[0]; held.vk = s[1]
      if (Math.abs(s[0]) > 0.0005) busy = true
      var docked = held.rail || held.snap ? 1 : 0, low = held.snap ? shelf.y + shelf.h - rail.y - rail.h : 0
      s = still ? [0, 0] : Motion.spring(held.dock - docked, held.vd, 38, dt)
      held.dock = docked + s[0]; held.vd = s[1]
      if (Math.abs(s[0]) > 0.002) busy = true
      s = still ? [0, 0] : Motion.spring(held.down - low, held.vl, 38, dt)
      held.down = low + s[0]; held.vl = s[1]
      if (Math.abs(s[0]) > 0.3) busy = true
    }
    if (ringOff) {
      var on = false
      for (var j = 0; j < 4; j++) { var e = "xywh"[j]; s = Motion.spring(ringOff[e], ringOff.v[e], 52, dt); ringOff[e] = s[0]; ringOff.v[e] = s[1]; if (Math.abs(s[0]) > 0.2) on = true }
      if (on) { busy = true; ringOff = ringOff } else ringOff = null
      ringMoved()
    }
    compose()
    if (!busy) {
      tick.stop()
      if (shown && p === 0 && target === 0 && !swiping) hide()
    }
  }
  signal ringMoved()

  // ---- opening and closing
  // Making the window, picturing every app and drawing it all for the first time
  // takes far longer than a flick. So it is all kept standing by, unseen, and
  // brought up to date whenever windows come, go or move. Nothing is drawn or
  // captured in between.
  property bool standby: false
  function prepare() {
    if (shown || !desktop) return
    var s = desktop.fullscreen ? null : desktop.snapshot()
    if (!s) { standby = false; return }
    snap = s; cur = s.cur; look = s.cur; p = 0; vel = 0; off = {}; pan = middle(cur); panStop()
    names()
    compose()
    // Wait on the screen in use, so it is ready there and in nobody's way elsewhere.
    if (standby && panel.screen && panel.screen.name !== s.monitor) panel.remap()
    standby = true
  }
  function begin() {
    if (shown && (p > 0.02 || target === 1)) return true
    if (!desktop) return false
    var s = desktop.snapshot()
    if (!s) return false
    switcher.cancel()
    snap = s; cur = s.cur; look = s.cur
    pan = middle(cur); panStop()
    query = ""; ring = false; prefsOpen = false; held = null; dropped = null; swapped = null; going = null; off = {}; ringOff = null
    superDown = false; clearing = 0; closing = ""; closedAt = null; flung = null; spent = null; risen = 0; gap = null; slotWas = null; sent = {}; assist = null
    names()
    sel = favourite(cur)
    revealed = false
    drawn = 0; lag = 0; lagVel = 0
    marks = []; frames = 0; slow = 0; worst = 0; mark("begin")
    shown = true
    desktop.watching = true
    if (standby && panel.screen && panel.screen.name !== s.monitor) panel.remap()
    // Only what is in front of you has to be of this very moment.
    for (var i = 0; i < thumbs.count; i++) { var t = thumbs.itemAt(i); if (t && t.w && t.w.ws === cur) t.renew() }
    desktop.refresh()
    revealLate.restart()
    compose()
    tick.start()
    maybeReveal()
    return true
  }
  // Set `timing` to see in the shell's log where an opening spends its time.
  readonly property bool timing: false
  property var marks: []
  property int frames: 0
  property int slow: 0
  property real worst: 0
  function mark(what) { if (timing) marks.push(what + " " + (marks.length ? Date.now() - marks.t0 : (marks.t0 = Date.now(), 0))) }
  Component.onCompleted: if (timing) console.info("liftoff timing: loaded", Qt.resolvedUrl("."))
  onRevealedChanged: if (revealed) mark("pictures")
  function hide() {
    mark("closed")
    if (timing) console.info("liftoff timing:", marks.join(", "), "| frames", frames, "slow", slow, "worst", Math.round(worst * 1000))
    shown = false; revealed = false; revealLate.stop()
    if (chosen && !chosen.id && target === 0) desktop.dropFocus()
    flung = null; fingersGone.stop(); going = null; again.stop(); risen = 0; gap = null; slotWas = null; assist = null
    held = null; dropped = null; prefsOpen = false
    if (desktop) desktop.watching = false
    prepare()
    if (!standby) { snap = null; disp = {}; raw = {}; off = {} }
  }
  function aim(to, speed, pace) {
    target = to
    // Letting go of a slow swipe settles gently; 2 is a brisk drag, 4 a flick, and a
    // key press (no speed at all) wants to be there.
    closeW = pace || 32
    if (to) going = null
    var flick = to && speed !== undefined ? Math.max(0, Math.min(1, (speed - 1.2) / 2.2)) : 0
    if (to) openW = speed === undefined ? 29 : 17 + 29 * flick
    vel = Motion.landing(speed === undefined ? vel : speed * (1 + 0.6 * flick), to - p, to ? openW : closeW)
    if (to === 0 && p <= 0 && vel < 0) vel = 0 // already home
    if (desktop) desktop.setOpen(to === 1, snap)
    tick.start()
  }
  // Picking somewhere to go is a decision: set off at once and arrive fast.
  function land() {
    mark("picked")
    aim(0, -6, 41)
  }
  function open(payload) { if (begin()) aim(1) }
  function close() { if (shown) leave() }
  function toggle() { if (target === 1) leave(); else open() }
  function leave(speed) {
    if (assist) { settled(); return }
    cancelDrag()
    query = ""; ring = false; prefsOpen = false
    if (look !== cur) rebase(function() { look = cur })
    aim(0, speed)
    if (snap && Object.keys(sent).length) {
      var id = favourite(cur)
      going = { ws: cur, id: id, from: 0, tries: 0 }
      landOn(id, cur)
      if (id) desktop.focusWindow(id)
      again.restart()
    }
  }
  // Where we are landing. Letting go of the keyboard can make Hyprland focus the
  // window we came from, and take its workspace back with it, most of all after
  // a quick tap. So say it again once the keyboard is free, and if it happens.
  property var going: null
  function send(to) {
    going = to
    if (to.id) desktop.focusWindow(to.id)
    else if (to.tries || to.ws !== snap.cur) desktop.focusWorkspace(to.ws)
    if (to.tries) return
    landOn(to.id, to.ws)
    again.restart()
  }
  // Where windows went from here. If the one with the keyboard was among them, or
  // nothing is left here, Hyprland would go after it when the overview is left.
  property var sent: ({})
  // The pointer stays where it is, and Hyprland focuses what is under it once the
  // overview lets go. For that moment the window that was picked goes first.
  // Without one, on an empty workspace, nothing may have the keyboard.
  property var chosen: null
  function keep(id) {
    if (!chosen || !id || id === chosen.id.replace(/^0x/, "")) return
    if (target === 1 || swiping || Date.now() > chosen.until || chosen.tries++ > 5) { chosen = null; return }
    var c = chosen
    Qt.callLater(function() { if (chosen === c) { if (c.id) desktop.focusWindow(c.id); else desktop.dropFocus() } })
  }
  function landOn(id, ws) { chosen = id || !on(ws).length ? { id: id, until: Date.now() + 700, tries: 0 } : null }
  function goAgain() {
    if (!going || target !== 0 || swiping || going.tries++ >= 4) return
    send(going)
    if (chosen && !chosen.id) desktop.dropFocus()
  }
  Timer { id: again; interval: 60; onTriggered: root.goAgain() }
  function jump(ws, id) {
    if (!snap || ids.indexOf(ws) === -1) return
    cancelDrag()
    // Switch underneath straight away, so the desktop is ready when we land.
    send({ ws: ws, id: id || "", from: snap.cur, tries: 0 })
    rebase(function() { assist = null; cur = ws; look = ws; if (id) { sel = id; raise(id) } })
    query = ""; ring = false; prefsOpen = false
    land()
  }
  // Any number, also one with nothing on it: that one grows out of the rail.
  function goTo(n) {
    if (!snap || !(n > 0)) return
    if (n === cur) { leave(); return }
    if (ids.indexOf(n) === -1) {
      var from = {}
      from["p" + n] = cellOf(n)
      rebase(function() { snap = Object.assign({}, snap, { ids: ids.concat([n]).sort(function(x, y) { return x - y }) }) }, from)
      sel = ""
    }
    jump(n)
  }
  // Something else changed the workspace, such as a click in the bar: go along.
  function went(n) {
    if (target !== 1 || !shown || !snap || !(n > 0) || n === cur || swapped || dropped) return
    if (ids.indexOf(n) === -1 && Math.floor((n - 1) / 10) !== Math.floor((cur - 1) / 10)) { if (n < 9000) leave(); return } // on another monitor
    goTo(n)
  }
  function pick(id) { var w = win(id); if (assist) give(id); else if (w && w.ws === Layout.DOWN) bringBack(w); else if (w) jump(w.ws, id) }
  // It lands on top of the others there, as it will be on the desktop.
  function raise(id, more) { snap = Object.assign({}, snap, { wins: wins.map(function(w) { return w.id === id ? Object.assign({}, w, { order: -1 }, more) : w }) }) }
  // A minimized window comes back to the workspace you are on, as it does from the dock.
  function bringBack(w) {
    cancelDrag()
    going = { ws: cur, id: w.id, from: snap.cur, tries: 0 }
    landOn(w.id, cur)
    desktop.restoreWindow(w.id, cur)
    desktop.refresh()
    again.restart()
    rebase(function() { raise(w.id, { ws: cur }); look = cur; sel = w.id })
    // Until Hyprland has it there too, what it says is about before.
    var want = {}
    want[w.id] = cur
    swapped = want
    swapGiveUp.restart()
    query = ""; ring = false; prefsOpen = false
    land()
  }
  function fresh() {
    var plan = Layout.insert(desktop.used().concat(ids), ids[ids.length - 1], Infinity, cur)
    var n = plan && !plan.moves.length ? plan.at : desktop.freeWorkspace(cur)
    if (!n) return
    var a = snap.area, d = disp.plus, from = {}
    from["p" + n] = { x: d.x, y: d.y, k: d.nw / a.w, nw: a.w, nh: a.h, o: 1 }
    send({ ws: n, id: "", from: snap.cur, tries: 0 })
    rebase(function() {
      snap = Object.assign({}, snap, { ids: ids.concat([n]).sort(function(x, y) { return x - y }) })
      cur = n; look = n; sel = ""
    }, from)
    ring = false
    land()
  }

  // ---- Alt + Tab
  // native/liftoff.lua watches the keys and does the switching. When Alt stays down, this
  // shows what there is to choose from, the way Fathom does: it is Fathom's own view, see
  // fathom/. The overview has no part in it but to get out of the way.
  property alias switcher: switcher
  Fathom.Fathom { id: switcher; desktop: root.desktop; wallpaper: paper.source; wallpaperSize: panel.decode }
  function switching(turn, what, windows) {
    switcher.told(turn, what, windows)
    if (what === "tap" || (what === "show" && switcher.revealed)) stepAside(what === "tap")
  }
  function stepAside(now) {
    chosen = null; going = null; again.stop(); sent = {}
    if (!shown || swiping) return
    if (assist) rebase(function() { assist = null })
    if (target === 1) leave()
    if (now) { p = 0; vel = 0; tick.stop(); hide() }
  }

  Timer {
    // While the overview is up the native plugin has to keep hearing so.
    interval: 2000; repeat: true
    running: root.shown && root.target === 1
    onTriggered: root.desktop.setOpen(true, root.snap)
  }

  // The first frames wait for the pictures of the current workspace, so the
  // desktop never flashes; but never for long.
  function maybeReveal() {
    if (!shown || revealed) return
    var l = on(cur)
    for (var i = 0; i < thumbs.count; i++) {
      var t = thumbs.itemAt(i)
      if (t && !t.ready && l.some(function(w) { return w.id === t.windowId })) return
    }
    if (thumbs.count >= l.length && backdrop.status !== Image.Loading) revealed = true
  }
  Timer { id: revealLate; interval: 150; onTriggered: { if (!root.revealed) root.mark("gave up waiting, wallpaper " + backdrop.status); root.revealed = root.shown } }
  onOpenedChanged: if (opened) Qt.callLater(function() { scene.forceActiveFocus() })

  // ---- the swipe
  property bool swiping: false
  property bool coasted: false // let go already, though the trackpad has not said so
  property real pull: 0
  property real speed: 0       // trackpad px per ms, up is positive
  property real stamp: 0
  property real back: 0
  readonly property real travel: Motion.TRAVEL[prefs.travel]

  function swipeBegin() {
    if (held) return
    if (assist) { settled(); return }
    coasted = false; speed = 0; stamp = 0; back = 0
    if (prefs.swipe === "snap") { pull = 0; swiping = false; snapping = true; return }
    snapping = false
    if (!begin()) return
    grab()
  }
  function grab() {
    pull = Motion.unrubber(p)
    lag = 0; lagVel = 0
    swiping = true
    coasted = false
    vel = 0
  }
  property bool snapping: false
  function swipeMove(up, ms) {
    var dt = stamp ? Math.max(4, Math.min(40, ms - stamp)) : 8
    stamp = ms
    if (snapping) {
      pull += up
      if (Math.abs(pull) > 24) { snapping = false; if (pull > 0) { if (target === 0) open() } else if (target === 1) leave() }
      return
    }
    if (coasted) {
      // Fingers lift one by one and drag a few px doing it. Only a clear turn
      // back means they are still in charge.
      back += up * (target ? -1 : 1)
      if (back < 14) return
      back = 0
      grab()
    }
    if (!swiping) return
    speed += (up / dt - speed) * 0.45
    pull = Math.max(0, Math.min(1.6, pull + up / travel))
    vel = speed * 1000 / travel
    if (onScreen) {
      p = Math.max(0, Motion.rubber(pull) + lag)
      compose()
    }
    if (speed > 1 || speed < -1) flick.restart()
    else flick.stop()
  }
  // A quick swipe that goes quiet has been let go: carry it on rather than
  // hang for the 20 to 70 ms the trackpad takes to be sure.
  Timer { id: flick; interval: 20; onTriggered: if (root.swiping) { root.release(); root.coasted = true; root.back = 0 } }
  function swipeEnd(cancelled) {
    flick.stop()
    snapping = false
    coasted = false
    if (!swiping) return
    if (cancelled) speed = 0
    release()
  }
  function release() {
    swiping = false
    var v = Motion.clampSpeed(speed * 1000 / travel), reached = Motion.rubber(pull), late = !onScreen
    lag = 0; lagVel = 0
    mark("release")
    if (Motion.releaseOpens(reached, v)) {
      aim(1, p > 1 ? 0 : v)
      // Nothing seen yet: keep the push, but not so much that it is a blur.
      if (late) vel = Math.min(vel, 9)
    }
    else leave(late ? 0 : v)
  }

  // ---- selection
  function select(id) {
    if (!superDown) closedAt = null
    if (!ring) { ring = true; ringOff = null }
    else if (id !== sel && sel && !still) {
      var a = box("w" + sel), b = box("w" + id), z = ringOff, n = { v: {} }
      for (var i = 0; i < 4; i++) { var e = "xywh"[i]; n[e] = a[e] + (z ? z[e] : 0) - b[e]; n.v[e] = z ? z.v[e] : 0 }
      ringOff = n
    }
    sel = id
    ringMoved()
    tick.start()
  }
  function preview(ws) { rebase(function() { look = ws }); sel = favourite(ws); ringOff = null; ringMoved() }
  function arrow(dx, dy) {
    var at = ring ? win(sel) : null
    if (prefs.view === "strip" && !assist && dx && !(at && at.ws === Layout.DOWN)) {
      var n = ids[ids.indexOf(look) + dx]
      if (n !== undefined) { preview(n); ring = true }
      return
    }
    if (!ring && sel) { select(sel); return }
    var r = {}
    wins.forEach(function(w) { if ((hit(w) && offered(w)) || w.id === sel) r[w.id] = raw["w" + w.id] })
    if (!sel) { for (var first in r) { select(first); return } return }
    var to = Layout.nearest(r, sel, dx, dy)
    if (to) { select(to); reveal(win(to).ws) }
  }
  // Can this one be chosen? Filling the rest of a snap layout, not one that has its spot.
  function offered(w) { return !assist || assist.who.indexOf(w.id) === -1 }
  function search(text) {
    query = text
    if (!text) return
    var w = win(sel)
    if (!(ring && w && hit(w))) { w = null; for (var i = 0; i < wins.length && !w; i++) if (hit(wins[i]) && offered(wins[i])) w = wins[i] }
    if (w) turnTo(w)
  }
  function turnTo(w) {
    if (prefs.view === "strip" && !assist && look !== w.ws && w.ws !== Layout.DOWN) preview(w.ws)
    select(w.id)
    reveal(w.ws)
  }
  function key(event) {
    var k = event.key, text = event.text
    event.accepted = true
    if (k === Qt.Key_Meta || k === Qt.Key_Super_L || k === Qt.Key_Super_R) { superDown = true; return }
    if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) { event.accepted = false; return }
    if (k === Qt.Key_Escape) {
      if (prefsOpen) prefsOpen = false
      else if (held && held.moved) cancelDrag()
      else if (query) query = ""
      else leave()
      return
    }
    if (target !== 1 || held) return
    if (k === Qt.Key_Return || k === Qt.Key_Enter) { var w = win(sel); if (w && hit(w) && offered(w)) pick(sel); else if (!query && !assist) jump(look) }
    else if (k === Qt.Key_Left) arrow(-1, 0)
    else if (k === Qt.Key_Right) arrow(1, 0)
    else if (k === Qt.Key_Up) arrow(0, -1)
    else if (k === Qt.Key_Down) arrow(0, 1)
    else if (k === Qt.Key_Backspace) search(query.slice(0, -1))
    else if (!query && !assist && text === ",") prefsOpen = !prefsOpen
    else if (!query && !assist && /^[0-9]$/.test(text)) {
      var slot = Number(text) || 10
      var to = Math.floor((snap.cur - 1) / 10) * 10 + slot
      if (!desktop.elsewhere(to)) goTo(to)
    }
    else if (text.length === 1 && text.charCodeAt(0) >= 32 && text.charCodeAt(0) !== 127 && (query || text !== " ")) search(query + text.toLowerCase())
    else event.accepted = false
  }

  // ---- pointer
  function inside(r, x, y) { return x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h }
  // Within a workspace floating windows are in front, then the most recently used.
  function above(w) { return (w.floating ? 50 : 0) + 40 - w.order / 25 }
  function windowAt(x, y) {
    var best = null
    wins.forEach(function(w) {
      var b = box("w" + w.id)
      if (b.o < 0.5 || !inside(b, x, y)) return
      if (!best || above(w) > above(best)) best = w
    })
    return best
  }
  function workspaceAt(x, y) {
    if (prefs.view === "spread") return 0
    if (inside(box("p" + big), x, y)) return big
    for (var i = 0; i < ids.length; i++) if (inside(box("p" + ids[i]), x, y)) return ids[i]
    return 0
  }
  // The strip above a workspace, with its number: take the whole thing by that.
  readonly property int headH: 26
  function headAt(x, y) {
    if (prefs.view === "spread") return 0
    for (var i = 0; i < ids.length; i++) {
      // The risen one reaches a little lower, or its own edge would let go of it.
      var b = raw["p" + ids[i]]
      if (b && b.o > 0.5 && inside({ x: b.x, y: b.y - headH, w: b.nw * b.k, h: headH + (ids[i] === risen ? 6 : 0) }, x, y)) return ids[i]
    }
    return 0
  }
  // Pointing at that strip, a title bar comes up out of the workspace: drag it by
  // that, or close everything on it.
  readonly property int gripped: {
    if (target !== 1 || p < 0.6 || held || prefsOpen || assist || !pointer.containsMouse) return 0
    var x = pointer.mouseX, y = pointer.mouseY
    return spent && Math.hypot(x - spent.x, y - spent.y) < 8 ? 0 : headAt(x, y)
  }
  function onClose(ws, x, y) {
    var b = raw["p" + ws]
    return !!b && on(ws).length > 0 && inside({ x: b.x + b.nw * b.k - headH - 5, y: b.y - headH, w: headH + 5, h: headH }, x, y)
  }
  readonly property bool closeHot: gripped > 0 && onClose(gripped, pointer.mouseX, pointer.mouseY)
  property int risen: 0
  onGrippedChanged: Qt.callLater(rise)
  onHeldChanged: if (!held) Qt.callLater(rise)
  function rise() {
    if (held || !shown || risen === gripped) return
    var quiet = Object.keys(off).length === 0
    rebase(function() { risen = gripped })
    if (quiet) for (var k in off) off[k].pace = 55 // as quick as the bar, unless things are on their way elsewhere
  }
  // Where a held workspace would go: by the places themselves, as it is over them.
  function slotAt(x, y) {
    for (var i = 0; i < ids.length; i++) { var r = raw["p" + ids[i]]; if (inside({ x: r.x, y: r.y - headH, w: r.nw * r.k, h: r.nh * r.k + headH }, x, y)) return ids[i] }
    return 0
  }
  function atPlus(x, y) { return disp.plus && disp.plus.o > 0.5 && inside(box("plus"), x, y) }

  // Super + W closes the window you point at, or the one the arrow keys chose.
  property bool superDown: false
  onSuperDownChanged: if (superDown && !ring && target === 1 && !held) { var w = toClose(); if (w) select(w.id) }
  property string closing: ""
  property var closedAt: null
  function toClose() {
    if (target !== 1 || p < 0.6 || swiping || held || dropped || swapped || prefsOpen || assist) return null
    if (ring && win(sel) && !closedAt) return win(sel)
    var x = pointer.mouseX, y = pointer.mouseY, w = pointer.containsMouse ? windowAt(x, y) : null
    // Pressed again without moving, it goes on in that workspace, never in another
    // that slid under the pointer.
    if (closedAt && closedAt.key) return null
    if (w && closedAt && Math.hypot(x - closedAt.x, y - closedAt.y) < 8 && w.ws !== closedAt.ws) return null
    return w
  }
  function closeOne() {
    var w = toClose()
    if (!w || w.id === closing) return
    closing = w.id
    var seen = pointer.containsMouse ? windowAt(pointer.mouseX, pointer.mouseY) : null
    closedAt = { x: pointer.mouseX, y: pointer.mouseY, ws: w.ws, key: !seen || seen.id !== w.id }
    ring = false
    closeGiveUp.restart()
    desktop.closeWindow(w.id)
    desktop.refresh()
  }
  // Super + Shift + a number takes the same window to that workspace, from where it is.
  function sendOne(slot) {
    var w = toClose(), n = rail.base + slot, d = w ? disp["w" + w.id] : null
    if (!d || !(slot > 0 && slot <= 10) || n === w.ws || w.id === closing || desktop.elsewhere(n)) return
    var seen = pointer.containsMouse ? windowAt(pointer.mouseX, pointer.mouseY) : null
    if (seen && seen.id === w.id) {
      // Pressed again, it is the turn of the next one there.
      closedAt = { x: pointer.mouseX, y: pointer.mouseY, ws: w.ws, key: false }
      ring = false
    }
    var at = { x: d.x, y: d.y, k: d.k, nw: d.nw, nh: d.nh, o: 1 }
    if (ids.indexOf(n) === -1) insert({ id: w.id, from: w.ws }, null, at, n)
    else put(w.id, n, at)
  }
  Timer { id: closeGiveUp; interval: 1500; onTriggered: root.closing = "" }

  // Two fingers up on a workspace throw it away. It goes along with them, and comes
  // back if they let go too soon, or if something on it has to ask first.
  property var flung: null     // { ws, y, v, h, to: "" while held, "back" or "away" }
  property int clearing: 0
  property string axis: ""     // what this movement of two fingers is about
  property real axisX: 0
  property real axisY: 0
  property real fingerAt: 0
  function fingers(dx, dy, ended) {
    var now = Date.now(), dt = Math.max(6, Math.min(40, now - fingerAt)) / 1000
    if (now - fingerAt > 150) { axis = ""; axisX = 0; axisY = 0 }
    if (ended) { letGo(); panLetGo(now - fingerAt > 90 ? 0 : panVel); axis = ""; axisX = 0; axisY = 0; fingerAt = 0; return }
    fingerAt = now
    if (target !== 1 || p < 0.6 || swiping || held || dropped || swapped || prefsOpen || assist) return
    if (axis === "") {
      axisX += dx; axisY += dy
      if (Math.hypot(axisX, axisY) < 5) return
      dx = axisX; dy = axisY
      axis = Math.abs(dx) >= Math.abs(dy) ? "x" : "y"
      if (axis === "y") {
        var ws = pointer.containsMouse ? workspaceAt(pointer.mouseX, pointer.mouseY) || headAt(pointer.mouseX, pointer.mouseY) : 0
        if (!ws || !on(ws).length || (flung && flung.to === "away")) axis = "none"
        else flung = { ws: ws, y: flung && flung.ws === ws ? flung.y : 0, v: 0, h: raw["p" + ws].nh * raw["p" + ws].k, to: "" }
      }
    }
    if (axis === "x") scroll(dx, 0, true)
    if (axis !== "y" || !flung || flung.to) return
    flung.v += (dy / dt - flung.v) * 0.45
    // Down there is nothing to do: it only gives a little.
    flung.y += flung.y > 0 || (flung.y === 0 && dy > 0) ? dy * 0.2 : dy
    fingersGone.restart()
    compose()
  }
  Timer { id: fingersGone; interval: 110; onTriggered: root.letGo() }
  // In your hand, one way or the other: in front of everything else.
  function carrying(ws) { return (held !== null && held.moved === true && held.ws === ws) || (flung !== null && flung.ws === ws) }
  function letGo() {
    fingersGone.stop()
    if (!flung || flung.to) return
    if (Date.now() - fingerAt > 90) flung.v = 0
    var away = flung.y < -flung.h * 0.4 || (flung.y < -24 && flung.v < -600)
    flung.to = away && flung.v < 300 ? "away" : "back"
    axis = "none"
    tick.start()
  }
  function flingStep(dt) {
    var f = flung
    if (!f || !f.to) return false
    var end = f.to === "away" ? -f.h * 1.2 : 0, s = still ? [0, 0] : Motion.spring(f.y - end, f.v, f.to === "away" ? 34 : 32, dt)
    f.y = end + s[0]; f.v = s[1]
    var there = Math.abs(s[0]) < 1 && Math.abs(s[1]) < 20
    if (f.to === "back") { if (there) flung = null; return !there }
    if (!f.sent && f.y < -f.h) { f.sent = true; clearOne(f.ws) }
    return !there
  }
  function flingOver() {
    var f = flung
    if (!f || !f.sent || on(f.ws).length) return
    // Gone, or still here because it is the one you are on: then it is there, empty.
    var from = {}
    if (raw["p" + f.ws]) from["p" + f.ws] = Object.assign({}, raw["p" + f.ws], { o: 0 })
    rebase(function() { flung = null }, from)
  }

  function clearOne(ws) {
    if (!ws || swiping || dropped || swapped || !on(ws).length) return
    clearing = ws
    spent = { x: pointer.mouseX, y: pointer.mouseY, t: Date.now() }
    clearGiveUp.restart()
    desktop.clearWorkspace(ws)
    desktop.refresh()
  }
  // Whatever is still there by then wants an answer first: show it again.
  Timer { id: clearGiveUp; interval: 1500; onTriggered: { if (root.on(root.clearing).length) { root.spent = null; if (root.flung) { root.flung.to = "back"; root.flung.sent = false; tick.start() } } root.clearing = 0 } }
  // Where the last one was closed. The next one slides under the pointer, and is not
  // a choice until that moves, so pressing twice never closes two.
  property var spent: null

  property var dropped: null
  Timer { id: dropGiveUp; interval: 400; onTriggered: { root.dropped = null; root.follow(); root.compose() } }

  function press(x, y) {
    if (target !== 1 || p < 0.35 || swiping || dropped || swapped || held) return
    if (prefsOpen) { prefsOpen = false; return }
    // The second half of a double click on a close button is not about what came after.
    if (spent && Date.now() - spent.t < 700 && Math.hypot(x - spent.x, y - spent.y) < 8) return
    if (assist) {
      var pick = offerAt(x, y)
      held = { none: true, give: pick ? pick.id : "", dead: !pick && windowAt(x, y) !== null, sx: x, sy: y }
      pressed = held.give
      return
    }
    if (railHot) { held = { none: true, go: railHot, sx: x, sy: y }; return }
    if (cellAt(x, y)) { held = { none: true, dead: true, sx: x, sy: y }; return } // not ours to go to
    if (gripped && onClose(gripped, x, y)) { held = { none: true, close: gripped, sx: x, sy: y }; return }
    var head = headAt(x, y), w = head ? null : windowAt(x, y)
    var ws = head || (w ? 0 : workspaceAt(x, y))
    if (!w && !ws) { held = { none: true, dead: raw.row.o > 0 && inside(box("row"), x, y), sx: x, sy: y }; return }
    var d = disp[w ? "w" + w.id : "p" + ws]
    held = {
      id: w ? w.id : "", ws: ws, from: w ? w.ws : ws, sx: x, sy: y, x: x, y: y, moved: false, over: 0,
      gx: (x - d.x) / (d.nw * d.k), gy: (y - d.y) / (d.nh * d.k),
      k: d.k, want: d.k, vk: 0, rail: 0, dock: 0, vd: 0, snap: null, down: 0, vl: 0, spot: null, snug: Infinity, nw: d.nw, nh: d.nh, vx: 0, vy: 0, t: Date.now()
    }
    pressed = held.id
  }
  function drag(x, y) {
    var h = held
    if (!h) {
      if (target !== 1 || p < 0.9) return
      var w = windowAt(x, y)
      if (closedAt && Math.hypot(x - closedAt.x, y - closedAt.y) < 8) return
      closedAt = null
      if (w && !offered(w)) return
      if (w) { if (sel !== w.id || !ring) select(w.id) }
      else if (ring && !query && !assist) ring = false
      return
    }
    if (h.none) return
    if (!h.moved) {
      if (Math.hypot(x - h.sx, y - h.sy) < 6 || prefs.view === "spread") return
      h.moved = true
      pressed = ""
    }
    var now = Date.now(), dt = Math.max(4, now - h.t) / 1000
    h.vx += ((x - h.x) / dt - h.vx) * 0.5
    h.vy += ((y - h.y) / dt - h.vy) * 0.5
    h.t = now; h.x = x; h.y = y
    retarget(h, x, y)
    compose()
    tick.start()
  }
  // Every number there is, along the top. Click one to go there; drop a workspace on
  // one to give it that number, or a window to put it there. One on another monitor
  // is not on offer.
  readonly property var rail: {
    var a = snap ? snap.area : { x: 0, y: 0, w: 1, h: 1 }, w = Style.space(44), g = Style.space(3), h = Style.space(32)
    return { x: a.x + (a.w - 10 * w - 9 * g) / 2, y: a.y + 14, w: w, h: h, gap: g, base: Math.floor((cur - 1) / 10) * 10 }
  }
  function cellAt(x, y) {
    var r = rail, i = Math.floor((x - r.x + r.gap / 2) / (r.w + r.gap)), n = r.base + i + 1
    return y <= r.y + r.h + (held && held.moved ? 10 : 4) && i >= 0 && i < 10 ? n : 0
  }
  function railAt(x, y) { var n = cellAt(x, y); return n && !desktop.elsewhere(n) ? n : 0 }
  readonly property int railHot: target === 1 && p > 0.6 && !held && !prefsOpen && !assist && pointer.containsMouse ? railAt(pointer.mouseX, pointer.mouseY) : 0
  function cellOf(n) {
    var r = rail, a = snap.area
    return { x: r.x + (n - r.base - 1) * (r.w + r.gap), y: r.y, k: r.w / a.w, nw: a.w, nh: a.h, o: 0 }
  }
  // What is held never covers the numbers: nearing them it gets smaller, and it
  // stops just below them.
  function under(h) { return rail.y + rail.h + 4 + h.down + (h.ws ? headH + 4 : 8) }
  function least(h) { return Math.min(scaleOf(h.from), Style.space(190) / h.nw) }
  // Out of the row, a window is as large as on the workspace in front.
  function scaleOf(ws) { return (raw["p" + ws] || raw["p" + big]).k }
  function heldAt(h) {
    var low = under(h), x = h.x - h.gx * h.nw * h.k, y = Math.max(low, h.y - h.gy * h.nh * h.k)
    return { x: x + (h.x - h.nw * h.k / 2 - x) * h.dock, y: y + (low - y) * h.dock }
  }
  // Over other tiles, there or on its own workspace: which one makes room, and on
  // which side. Over the place it came from, none does.
  function spotFor(h, x, y) {
    var w = h.id && h.over > 0 ? win(h.id) : null, any = w && !w.floating ? desktop.halves(h.over) : ""
    if (!any || on(h.over).some(function(t) { return t.full })) return null
    var d = raw["p" + h.over], tiles = on(h.over).filter(function(t) { return !t.floating }), after = null
    x = (x - d.x) / d.k; y = (y - d.y) / d.k
    if (h.over === h.from) {
      if (inside(w, x, y)) return null
      if (h.left !== snap) { h.left = snap; h.after = Layout.without(tiles, h.id) }
      after = h.after
      tiles = tiles.filter(function(t) { return t.id !== h.id })
    }
    return Layout.nest(tiles, x, y, any === "any", h.spot, after)
  }
  // Anything held that is not minimized yet can be, by dropping it in the row: everything
  // down there is that. With nothing in it there is no row, but a place for one instead of
  // the search line.
  readonly property bool lowering: held !== null && held.moved === true && !!held.id && held.from !== Layout.DOWN
  function atRow(y) { return y >= (raw.row.o ? raw.row.y - headH : snap.area.y + snap.area.h - Layout.FOOT) }
  function retarget(h, x, y) {
    h.rail = railAt(x, y)
    h.snap = snapAt(h, x, y)
    if (h.rail || h.snap) {
      h.spot = null
      openGap(null)
      h.over = ids.indexOf(h.rail) === -1 ? 0 : h.rail
      h.want = Math.min(least(h), h.snug)
      held = h
      heldChanged()
      return
    }
    if (!h.ws && atRow(y)) {
      openGap(null)
      h.over = Layout.DOWN
      h.spot = null
      h.want = Layout.small(snap.area, { w: h.nw, h: h.nh }) * 1.04
      held = h
      heldChanged()
      return
    }
    var aim = h.ws ? { over: slotAt(x, y) } : aimAt(x, y, h.from)
    if (cellAt(x, y) || (aim.gap && !roomFor(h, aim.gap))) aim = { over: 0 }
    h.over = aim.over
    var small = scaleOf(h.over > 0 ? h.over : h.from)
    h.want = prefs.view === "strip" && (h.over < 0 || (h.over !== look && y < raw["p" + look].y)) ? raw.ghost.nw / snap.area.w * (h.ws ? 1.04 : 1.35) : small * 1.04
    h.spot = spotFor(h, x, y)
    // Small enough to leave the half it would take in sight, and no larger again
    // on the way elsewhere, or it would swell and shrink with all it passes.
    if (h.spot) { var t = win(h.spot.onto); h.snug = raw["p" + h.over].k * 0.35 * Math.min(t.w / h.nw, t.h / h.nh) }
    else if (h.over === h.from) h.snug = Infinity
    openGap(aim.gap || null)
    // Small enough to sit in the slot, so you see where it is going.
    if (gap && gap.at < ids.length && inside({ x: raw.slot.x - 40, y: raw.slot.y - headH, w: raw.slot.nw + 80, h: raw.slot.nh + headH }, x, y)) h.want = Math.min(small, raw.slot.nw * 0.74 / h.nw, raw.slot.nh * 0.62 / h.nh)
    // The last stretch, but never so much of the way that picking it up is enough.
    var end = rail.y + rail.h + 10, zone = Math.min(120, (h.sy - end) * 0.8)
    if (zone > 8) h.want = Math.min(h.want, least(h) + Math.max(0, small * 1.04 - least(h)) * Math.max(0, Math.min(1, (y - end) / zone)))
    if (h.gy > 0) h.want = Math.min(h.want, Math.max(least(h), (y - under(h)) / (h.gy * h.nh)))
    h.want = Math.min(h.want, h.snug)
    held = h
    heldChanged()
  }
  function lift(x, y) {
    var h = held
    held = null; pressed = ""
    if (!h) return
    if (h.none) {
      if (Math.hypot(x - h.sx, y - h.sy) > 12) return
      if (h.dead) return
      if (h.give !== undefined) { if (!h.give) settled(); else if (inside(box("w" + h.give), x, y)) give(h.give) }
      else if (h.go) { if (railAt(x, y) === h.go) goTo(h.go) }
      else if (h.close) { if (onClose(h.close, x, y)) clearOne(h.close) }
      else if (atPlus(x, y)) fresh()
      else leave()
      return
    }
    if (h.ws) {
      if (!h.moved) jump(h.ws)
      else if (h.rail && h.rail !== h.ws) swap(h.ws, h.rail)
      else if (h.over > 0 && h.over !== h.ws) swap(h.ws, h.over)
      else settle(h)
      return
    }
    if (!h.moved) {
      if (inside(box("w" + h.id), x, y)) pick(h.id)
      return
    }
    var at = resting(h), to = h.over
    if (h.snap) { snapTo(h, at); return }
    if (h.rail && !to) { insert(h, null, at, h.rail); return }
    if (to === -1 && gap) { insert(h, gap, at); return }
    if (to === Layout.DOWN && h.from !== to) { minimize(h.id, at); return }
    // Beside one on its own workspace, unless that is where it is already.
    var s = h.spot, w = win(h.id), same = s && w && Math.max(Math.abs(s.x - w.x), Math.abs(s.y - w.y), Math.abs(s.w - w.w), Math.abs(s.h - w.h)) < 24
    if (to > 0 && (to !== h.from || (s && !same))) {
      put(h.id, to, at, h.spot)
      return
    }
    var f = {}
    f["w" + h.id] = at
    rebase(function() { gap = null }, f)
  }
  // Hold it where it was let go until Hyprland says where it landed.
  function put(id, to, at, spot) {
    var w = win(id)
    if (!w || w.ws !== to) sent[to] = true
    dropped = { id: id, ws: to, at: at, was: w && w.ws === to ? w : null }
    dropGiveUp.restart()
    desktop.moveWindow(id, to, spot || null)
    desktop.refresh()
    compose()
  }
  function minimize(id, at) {
    sent[Layout.DOWN] = true
    dropped = { id: id, ws: Layout.DOWN, at: at, was: null }
    dropGiveUp.restart()
    desktop.minimizeWindow(id)
    desktop.refresh()
    compose()
  }
  // The new workspace grows out of the slot, its neighbours take their new
  // numbers, and the window stays put until Hyprland says how it fits there.
  function insert(h, g, at, n) {
    var plan = n ? { at: n, moves: [] } : roomFor(h, g)
    if (!plan) { var f = {}; f["w" + h.id] = at; rebase(function() { gap = null }, f); return }
    var map = {}, from = {}, want = {}, a = snap.area, d = disp.slot
    plan.moves.forEach(function(m) { map[m[0]] = m[1] })
    var now = function(n) { return map[n] || n }
    var gone = h.from !== cur && on(h.from).length === 1 ? now(h.from) : 0
    ids.forEach(function(n) { if (map[n]) { from["p" + map[n]] = disp["p" + n] } })
    if (n) { d = cellOf(n); d = { x: d.x, y: d.y, nw: d.nw * d.k, nh: d.nh * d.k } }
    else if (g.at === ids.length) d = disp.plus
    from["p" + plan.at] = { x: d.x, y: d.y, k: Math.max(d.nw, 8) / a.w, nw: a.w, nh: a.h, o: 1 }
    var moved = {}
    for (var k in sent) moved[now(Number(k))] = true
    moved[plan.at] = true
    sent = moved
    dropped = { id: h.id, ws: plan.at, at: at }
    dropGiveUp.restart()
    rebase(function() {
      gap = null; slotWas = null
      snap = Object.assign({}, snap, {
        cur: now(snap.cur),
        ids: ids.map(now).filter(function(n) { return n !== gone }).concat([plan.at]).sort(function(x, y) { return x - y }),
        wins: wins.map(function(w) { return Object.assign({}, w, { ws: w.id === h.id ? plan.at : now(w.ws) }) })
      })
      cur = now(cur); look = look === h.from && gone ? cur : now(look)
    }, from)
    wins.forEach(function(w) { if (w.id === h.id || plan.moves.some(function(m) { return m[1] === w.ws })) want[w.id] = w.ws })
    swapped = want
    swapGiveUp.restart()
    desktop.insertWorkspace(plan.moves, h.id, plan.at)
    desktop.refresh()
  }
  // Back to its own place, at the speed it was let go.
  function settle(h) {
    var f = {}, at = resting(h)
    f["p" + h.ws] = at
    on(h.ws).forEach(function(w) { var d = disp["w" + w.id]; f["w" + w.id] = { x: d.x, y: d.y, k: d.k, nw: d.nw, nh: d.nh, o: 1, v: at.v } })
    rebase(function() {}, f)
  }
  // The two trade places here at once, or the one takes a number nothing had; Hyprland follows, and is not asked where
  // anything is until it has.
  property var swapped: null
  Timer { id: swapGiveUp; interval: 600; onTriggered: { root.swapped = null; root.follow() } }
  function swap(a, b) {
    var other = function(n) { return n === a ? b : n === b ? a : n }
    var from = {}, want = {}
    from["p" + b] = disp["p" + a]
    if (disp["p" + b]) from["p" + a] = disp["p" + b]
    rebase(function() {
      snap = Object.assign({}, snap, { cur: other(snap.cur), ids: ids.map(other).sort(function(x, y) { return x - y }), wins: wins.map(function(w) { return Object.assign({}, w, { ws: other(w.ws) }) }) })
      cur = other(cur); look = other(look)
    }, from)
    wins.forEach(function(w) { if (w.ws === a || w.ws === b) want[w.id] = w.ws })
    swapped = want
    swapGiveUp.restart()
    desktop.swapWorkspaces(a, b)
    desktop.refresh()
  }
  function resting(h) {
    var quiet = Date.now() - h.t > 80, spot = heldAt(h)
    return {
      x: spot.x, y: spot.y, k: h.k, nw: h.nw, nh: h.nh, o: 1,
      v: quiet ? {} : { x: Math.max(-2500, Math.min(2500, h.vx)), y: Math.max(-2500, Math.min(2500, h.vy)) }
    }
  }
  function cancelDrag() {
    var h = held
    held = null; pressed = ""
    if (!h || !h.moved) return
    if (h.ws) { settle(h); return }
    var f = {}
    f["w" + h.id] = resting(h)
    rebase(function() { gap = null }, f)
  }

  // ---- snap layouts
  // Near the numbers something held brings up the layouts there are, see lib/Snap.js. Let go
  // on a spot of one, it goes there on the workspace it is on, and the others are offered for
  // the spots that are left. Hyprland follows every step, so it can be left at any of them.
  readonly property var shelf: {
    var a = snap ? snap.area : { x: 0, y: 0, w: 1, h: 1 }, pad = Style.space(12), g = Style.space(16), n = Math.max(1, layouts.length)
    var w = Math.min(Style.space(104), (a.w - 40 - 2 * pad - (n - 1) * g) / n), W = n * w + (n - 1) * g + 2 * pad
    return { x: a.x + (a.w - W) / 2, y: rail.y + rail.h + Style.space(14), w: W, h: w * 0.58 + Style.space(20) + 2 * pad, tw: w, th: w * 0.58, pad: pad, gap: g }
  }
  property var layouts: []     // on that shelf
  readonly property bool shelved: held !== null && held.moved === true && held.shelf === true
  // A minimized window has no workspace, so it comes to the one you are on.
  function homeOf(h) { return h.from === Layout.DOWN ? cur : h.from }
  // Which spot of which layout x, y is at. In reach the shelf comes up, and it stays until the
  // pointer is below it again: what is there otherwise has to be in reach too.
  function snapAt(h, x, y) {
    if (h.ws) return null
    if (h.shelf === undefined) {
      var any = desktop.snaps(homeOf(h)), fits = Snap.LAYOUTS.filter(function(l) { return any === "any" || (any && Snap.holds(l, snap.area)) })
      if (fits.length) layouts = fits
      h.shelf = fits.length ? false : null
    }
    if (h.shelf === null) return null
    var s = shelf
    h.shelf = y < (h.shelf ? s.y + s.h + 12 : rail.y + rail.h + (prefs.view === "strip" ? 10 : Style.space(34)))
    if (!h.shelf || h.rail || !inside(s, x, y)) return null
    var i = Math.max(0, Math.min(layouts.length - 1, Math.floor((x - s.x - s.pad + s.gap / 2) / (s.tw + s.gap))))
    return { layout: layouts[i], spot: Snap.at(layouts[i], (x - s.x - s.pad - i * (s.tw + s.gap)) / s.tw, (y - s.y - s.pad) / s.th) }
  }

  // While its spots are filled: { ws, layout, who: the window in each or "", next: the spot to
  // fill or -1, first: the window it began with }
  property var assist: null
  readonly property int gapsOut: 2 * Style.gapsOut // Style has half of what Hyprland has
  function snapTo(h, at) {
    var l = h.snap.layout
    if (!win(h.id)) return
    assist = { ws: homeOf(h), layout: l, who: Snap.spots(l).map(function() { return "" }), next: h.snap.spot, first: h.id }
    give(h.id, at)
  }
  // The windows to choose from: those of the workspace first, minimized ones last.
  function offers() {
    var rank = function(w) { return w.ws === assist.ws ? 0 : w.ws === Layout.DOWN ? 2 : 1 }
    return wins.filter(offered).sort(function(a, b) { return rank(a) - rank(b) || a.order - b.order })
  }
  function offerAt(x, y) { var w = windowAt(x, y); return w && offered(w) ? w : null }
  // Those of the workspace that have a tile there and no spot yet.
  function others() { return on(assist.ws).filter(function(w) { return !w.floating && offered(w) }) }
  function give(id, from) {
    var w = win(id), d = disp["w" + id], at = from || (d ? { x: d.x, y: d.y, k: d.k, nw: d.nw, nh: d.nh, o: 1 } : null)
    if (!w || !at || assist.next < 0 || dropped || swapped) return
    var who = assist.who.slice(), ws = assist.ws
    who[assist.next] = id
    var a = Object.assign({}, assist, { who: who, next: Snap.next(assist.layout, who) })
    rebase(function() { gap = null; slotWas = null; risen = 0; query = ""; assist = a })
    // With every spot taken there is no room for the others there: they move out, together.
    var rest = others().map(function(o) { return o.id }), to = a.next < 0 && rest.length ? desktop.freeWorkspace(ws) : 0
    var plan = Snap.arrange(a.layout, who, to ? [] : rest, snap.area)
    if (w.ws !== ws) sent[ws] = true
    if (to) sent[to] = true
    // Where it is already, there is no change to wait for.
    var be = Snap.box(plan.at[id], { x: 0, y: 0, w: snap.area.w, h: snap.area.h }, gapsOut), same = Math.max(Math.abs(be.x - w.x), Math.abs(be.y - w.y), Math.abs(be.w - w.w), Math.abs(be.h - w.h)) < 24
    dropped = { id: id, ws: ws, at: at, was: w.ws === ws && !same ? w : null }
    dropGiveUp.restart()
    desktop.arrange(ws, snap.area, plan, to ? rest : [], to) // it says when that is done
    tend()
    compose()
  }
  // Goes on to the next spot, for as long as there is one and a window for it.
  function tend() {
    var who = assist.who.map(function(id) { return win(id) ? id : "" }), l = offers()
    if (who.join() !== assist.who.join()) rebase(function() { assist = Object.assign({}, assist, { who: who, next: Snap.next(assist.layout, who) }) })
    if (assist.next < 0 || !l.length || !who.some(Boolean)) { if (!dropped) settled(); return }
    if (!win(sel) || !offered(win(sel))) { sel = l[0].id; ring = true; ringOff = null; ringMoved() }
  }
  // Everything is where it belongs, and where the desktop has it. So that is simply there again.
  function settled() {
    var a = assist, id = win(a.first) ? a.first : favourite(a.ws)
    held = null; pressed = ""
    going = null
    send({ ws: a.ws, id: id, from: snap.cur, tries: 0 })
    rebase(function() { assist = null; cur = a.ws; look = a.ws; sel = id; if (id) raise(id); pan = middle(cur); panStop(); p = 0; vel = 0 })
    // The rest has no part in that: it does not fly off first.
    for (var k in off) if (k !== "p" + a.ws && !on(a.ws).some(function(w) { return k === "w" + w.id })) delete off[k]
    query = ""; ring = false; prefsOpen = false
    compose()
    aim(0)
  }
  // The workspace is as large as life meanwhile. What has its spot is where it is on the
  // desktop, and the others stand in the spot that is next.
  function stage(out) {
    var f = snap.area, l = assist.next < 0 ? [] : offers(), S = {}
    for (var k in out) out[k] = Object.assign({}, out[k], { o: 0 })
    out.slot = { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }
    out["p" + assist.ws] = { x: f.x, y: f.y, k: 1, nw: f.w, nh: f.h, o: 1 }
    if (l.length) {
      var b = Snap.box(Snap.spots(assist.layout)[assist.next], f, gapsOut), pad = Math.min(24, b.w * 0.06)
      S = Layout.spread({ ids: [0], area: b, wins: l.map(function(w, i) { return { id: w.id, ws: 0, x: i, y: 0, w: w.w, h: w.h } }) },
        { x: b.x + pad, y: b.y + 56, w: b.w - 2 * pad, h: b.h - 104 })
    }
    wins.forEach(function(w) {
      var t = S[w.id] || (offered(w) ? null : { x: f.x + w.x, y: f.y + w.y, k: 1 })
      if (t) out["w" + w.id] = { x: t.x, y: t.y, k: t.k, nw: w.w, nh: w.h, o: 1 }
    })
    return out
  }

  function iconFor(cls) {
    var entry = cls ? DesktopEntries.heuristicLookup(cls) : null, names = []
    if (entry && entry.icon) names.push(entry.icon)
    if (cls) names.push(cls, cls.toLowerCase())
    var lib = shell ? shell.appLibrary : null
    if (lib) return lib.iconSource(names)
    for (var i = 0; i < names.length; i++) { var f = Quickshell.iconPath(names[i], true); if (f) return f }
    return Quickshell.iconPath("application-x-executable", true)
  }

  // ---- what it looks like
  property alias paper: paper
  Wallpaper { id: paper }
  OverlayWindow {
    id: panel
    shown: root.shown || root.standby
    WlrLayershell.namespace: "liftoff"
    shownKeyboardFocus: root.target === 1 ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    readonly property var area: root.snap ? root.snap.area : ({ x: 0, y: 0, w: 1, h: 1 })
    // Of the largest screen, not of this window: it has to stay the same while
    // unmapped, or the wallpaper would be decoded again at every opening.
    readonly property size decode: {
      var w = 1, h = 1
      Quickshell.screens.forEach(function(s) { w = Math.max(w, Math.ceil(s.width * s.devicePixelRatio)); h = Math.max(h, Math.ceil(s.height * s.devicePixelRatio)) })
      return Qt.size(w, h)
    }
    readonly property url wallpaper: paper.source
    onBackingWindowVisibleChanged: if (backingWindowVisible) root.mark("window")
    onStrictReadyChanged: if (strictReady) root.mark("screen")
    onContentRevealedChanged: if (contentRevealed) root.mark("shown")

    // The bar stays the real one: never covered, still clickable.
    mask: Region { x: panel.area.x; y: panel.area.y; width: root.target === 1 ? panel.area.w : 0; height: root.target === 1 ? panel.area.h : 0 }

    Item {
      id: scene
      x: panel.area.x; y: panel.area.y
      width: panel.area.w; height: panel.area.h
      clip: true
      // Standing by it is still drawn, once, too faint to change a single
      // pixel: that is what gets everything loaded.
      opacity: root.revealed ? 1 : 0.0015
      focus: true
      Keys.onPressed: function(event) { root.key(event) }
      Keys.onReleased: function(event) { if (event.key === Qt.Key_Meta || event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R) root.superDown = false }

      Item {
        // Everything inside is placed in screen coordinates.
        id: world
        x: -scene.x; y: -scene.y
        width: panel.width; height: panel.height

        Rectangle { anchors.fill: parent; color: Commons.Color.background }
        Image {
          id: backdrop
          anchors.fill: parent
          retainWhileLoading: true
          source: panel.wallpaper // kept decoded: a large one takes longer than a swipe
          sourceSize: panel.decode
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          mipmap: true
          onStatusChanged: root.maybeReveal()
        }

        Repeater {
          model: ScriptModel { values: root.prefs.view === "spread" ? root.ids.filter(function(n) { return n === root.cur }) : root.ids }
          Plate {
            required property int modelData
            z: root.carrying(modelData) ? 700 : modelData === root.big ? 20 : 10
            r: root.disp["p" + modelData] || null
            area: panel.area
            screen: Qt.size(panel.width, panel.height)
            wallpaper: panel.wallpaper
            decode: panel.decode
            dimmed: root.query !== "" && !root.on(modelData).some(root.hit)
          }
        }

        // The new-workspace slot, and in the strip the gap the large one left.
        Rectangle {
          readonly property var b: root.box("plus")
          readonly property bool hot: (root.held && root.held.over === -1 && root.gap && root.gap.at === root.ids.length) || (!root.held && pointer.containsMouse && root.atPlus(pointer.mouseX, pointer.mouseY))
          z: 12
          x: b.x; y: b.y; width: b.w; height: b.h
          visible: opacity > 0
          opacity: b.o * root.labels
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.background, hot ? 0.8 : 0.4)
          border.width: hot ? 2 : 1
          border.color: hot ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.4)
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "+"
            color: parent.hot ? Commons.Color.accent : Commons.Color.foreground
            font { family: Style.font.family; pixelSize: Style.font.iconLarge }
          }
        }
        Rectangle {
          // where a held window would get a workspace of its own
          readonly property var b: root.box("slot")
          z: 13
          x: b.x; y: b.y; width: Math.max(0, b.w); height: b.h
          visible: opacity > 0 && root.prefs.view !== "spread"
          opacity: b.o
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.accent, 0.16)
          border.width: 2
          border.color: Commons.Color.accent
          clip: true
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "+"
            color: Commons.Color.accent
            font { family: Style.font.family; pixelSize: Style.font.iconLarge }
          }
        }
        Rectangle {
          readonly property var b: root.box("ghost")
          z: 12
          x: b.x; y: b.y; width: b.w; height: b.h
          visible: opacity > 0
          opacity: b.o * root.labels
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.background, 0.3)
          border.width: 1
          border.color: Qt.alpha(Commons.Color.foreground, 0.25)
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: Commons.I18n.formatNumber((root.look - 1) % 10 + 1)
            color: Qt.alpha(Commons.Color.foreground, 0.65)
            font { family: Style.font.family; pixelSize: Style.font.iconLarge }
          }
        }

        Rectangle {
          // the row of minimized windows
          id: rowBox
          readonly property var b: root.box("row")
          readonly property bool hot: root.lowering && root.held.over === Layout.DOWN
          z: 90
          x: b.x; y: b.y; width: b.w; height: b.h
          visible: opacity > 0
          opacity: b.o
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.background, 0.86)
          border.width: hot ? 3 : 1
          border.color: hot ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.18)
          Rectangle {
            y: -root.headH
            width: word.implicitWidth + 12; height: Style.space(19)
            radius: Style.cornerRadius
            color: rowBox.hot ? Commons.Color.accent : Qt.alpha(Commons.Color.background, 0.86) // it lies on the wallpaper
            Text {
              id: word
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: strings.t(root.lowering ? "minimized.drop" : "minimized")
              color: rowBox.hot ? Commons.Color.background : Commons.Color.foreground
              font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
            }
          }
        }

        Repeater {
          id: thumbs
          model: ScriptModel { values: root.wins.map(function(w) { return w.id }) }
          onCountChanged: root.maybeReveal()
          Thumb {
            required property string modelData
            readonly property var w: root.win(modelData)
            windowId: modelData
            picture: root.desktop ? root.desktop.picture : null
            r: root.disp["w" + modelData] || null
            lifted: (root.held !== null && root.held.moved === true && root.held.id === modelData) || (root.dropped !== null && root.dropped.id === modelData)
            readonly property bool carried: w !== null && root.carrying(w.ws)
            pressed: root.pressed === modelData
            live: root.shown && root.revealed && !(root.desktop && root.desktop.parting[modelData])
            dimmed: w !== null && ((w.ws === root.clearing && !root.flung) || w.id === root.closing || (root.query !== "" && !root.hit(w) && root.offered(w)))
            lineWidth: root.desktop ? root.desktop.borderSize : 2
            // On the desktop the focused window has the accent border; as the
            // overview opens that hands over to the selection.
            line: lifted || (root.p < 0.02 && w && w.ws === root.cur && (root.target === 0 ? root.sel : root.favourite(root.cur)) === modelData)
              ? Commons.Color.accent : Qt.rgba(0.35, 0.35, 0.35, 0.67)
            z: lifted ? 800 : (carried ? 600 : 0) + (w && w.ws === root.big ? 200 : 100) + (w ? root.above(w) : 0)
            onReadyChanged: root.maybeReveal()
          }
        }

        Rectangle {
          // where you are
          readonly property var b: root.box("p" + root.cur)
          z: root.carrying(root.cur) ? 780 : 310
          x: b.x - 2; y: b.y - 2; width: b.w + 4; height: b.h + 4
          visible: opacity > 0
          opacity: root.prefs.view === "spread" ? 0 : root.labels * b.o
          color: "transparent"
          border.width: 2
          border.color: Commons.Color.foreground
        }
        Rectangle {
          // the workspace you are about to pick up, or have
          readonly property int ws: root.held && root.held.ws ? root.held.ws : root.risen
          property int last: 0
          onWsChanged: if (ws) last = ws
          readonly property var b: root.box("p" + last)
          z: root.held && root.held.moved ? 781 : 312
          x: b.x - 2; y: b.y - 2; width: b.w + 4; height: b.h + 4
          visible: opacity > 0
          opacity: ws ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(60) } }
          color: "transparent"
          border.width: 2
          border.color: Commons.Color.accent
        }
        Rectangle {
          // where a dragged window would go
          readonly property int over: root.held && root.held.moved && root.held.over > 0 && (root.held.over !== root.held.from || root.held.spot) ? root.held.over : 0
          readonly property var b: root.box("p" + over)
          z: 311
          visible: over > 0
          x: b.x - 3; y: b.y - 3; width: b.w + 6; height: b.h + 6
          color: Qt.alpha(Commons.Color.accent, spot ? 0 : 0.12)
          border.width: 3
          border.color: Commons.Color.accent
          readonly property var spot: over ? root.held.spot || null : null
          Rectangle {
            // and the half of a tile it would get there
            id: half
            readonly property var to: parent.spot
            readonly property real k: root.disp["p" + parent.over] ? root.disp["p" + parent.over].k : 0
            property var was: ({ x: 0, y: 0, w: 0, h: 0 })
            property bool glides: false
            property int last: 0
            onToChanged: {
              var over = to ? root.held.over : 0
              if (over !== last) glides = false
              if (to) was = to
              glides = to !== null
              last = over
            }
            component Glide: Behavior { enabled: half.glides; NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
            property real ax: was.x
            property real ay: was.y
            property real aw: was.w
            property real ah: was.h
            Glide on ax {}
            Glide on ay {}
            Glide on aw {}
            Glide on ah {}
            visible: to !== null
            x: 3 + ax * k; y: 3 + ay * k; width: aw * k; height: ah * k
            color: Qt.alpha(Commons.Color.accent, 0.35)
            border.width: 2
            border.color: Commons.Color.accent
          }
        }
        Rectangle {
          id: ringBox
          z: root.flung ? 807 : 320
          visible: opacity > 0
          opacity: root.ring && root.sel !== "" && root.target === 1 && root.p > 0.5 && !(root.held && root.held.moved) ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(70) } }
          color: "transparent"
          border.width: 3
          border.color: Commons.Color.accent
          radius: Style.cornerRadius
          readonly property var b: root.box("w" + root.sel)
          property var o: null
          Connections { target: root; function onRingMoved() { ringBox.o = root.ringOff ? { x: root.ringOff.x, y: root.ringOff.y, w: root.ringOff.w, h: root.ringOff.h } : null } }
          x: b.x + (o ? o.x : 0) - 3; y: b.y + (o ? o.y : 0) - 3
          width: b.w + (o ? o.w : 0) + 6; height: b.h + (o ? o.h : 0) + 6
        }

        Repeater {
          model: ScriptModel { values: root.prefs.view === "spread" ? [] : root.ids }
          Item {
            id: head
            required property int modelData
            readonly property var b: root.box("p" + modelData)
            readonly property bool here: modelData === root.cur
            readonly property bool hot: root.held ? root.held.ws === modelData || root.held.close === modelData : root.gripped === modelData
            z: root.carrying(modelData) ? 805 : 330
            x: b.x; y: b.y - root.headH
            visible: opacity > 0
            opacity: root.labels * b.o
            width: b.w; height: root.headH
            property real up: hot ? 1 : 0
            Behavior on up { NumberAnimation { duration: Style.duration(head.hot ? 80 : 60); easing.type: Easing.OutCubic } }

            Rectangle {
              width: Math.max(Style.space(19), num.implicitWidth + 8); height: Style.space(19)
              radius: head.here ? 0 : Style.cornerRadius
              color: head.here ? Commons.Color.foreground : Qt.alpha(Commons.Color.background, 0.86) // it lies on the wallpaper
              opacity: 1 - head.up
              Text {
                id: num
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: Commons.I18n.formatNumber((head.modelData - 1) % 10 + 1)
                color: head.here ? Commons.Color.background : Commons.Color.foreground
                font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
              }
            }
            // The title bar, drawn up out of the workspace's top edge.
            Item {
              anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: -2; rightMargin: -2 } // as wide as the outline
              height: parent.height * head.up
              visible: head.up > 0
              clip: true
              Rectangle {
                width: parent.width; height: head.height
                color: Commons.Color.accent
                Text {
                  anchors { left: parent.left; right: parent.right; leftMargin: 10; rightMargin: root.headH + 4; verticalCenter: parent.verticalCenter }
                  horizontalAlignment: Text.AlignLeft
                  textFormat: Text.PlainText
                  text: strings.t("workspace").arg(Commons.I18n.formatNumber((head.modelData - 1) % 10 + 1))
                  elide: Text.ElideRight
                  color: Commons.Color.background
                  font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
                }
                Rectangle {
                  id: shut
                  readonly property bool hot: head.hot && (root.closeHot || (root.held !== null && root.held.close === head.modelData))
                  visible: root.on(head.modelData).length > 0
                  anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter }
                  width: root.headH - 6; height: width
                  radius: Math.min(Style.cornerRadius, width / 2)
                  color: hot ? Commons.Color.background : "transparent"
                  Repeater {
                    model: [45, -45]
                    Rectangle {
                      required property int modelData
                      anchors.centerIn: parent
                      width: 11; height: 1.6; rotation: modelData; antialiasing: true
                      color: shut.hot ? Commons.Color.accent : Commons.Color.background
                    }
                  }
                }
              }
            }
          }
        }
        Repeater {
          model: ScriptModel { values: root.prefs.names === "show" ? root.wins.map(function(w) { return w.id }) : [] }
          Tag {
            required property string modelData
            readonly property var w: root.win(modelData)
            readonly property var b: root.box("w" + modelData)
            readonly property bool below: w !== null && (root.assist !== null || (root.prefs.view === "spread" && w.ws !== Layout.DOWN))
            readonly property bool up: root.held !== null && root.held.moved === true && root.held.id === modelData
            z: up ? 810 : w && root.carrying(w.ws) ? 806 : (w && w.ws === root.big ? 345 : 340) + (selected ? 1 : 0)
            name: root.titles[modelData] || ""
            number: below && w && w.ws > 0 ? Commons.I18n.formatNumber((w.ws - 1) % 10 + 1) : ""
            icon: w ? root.iconFor(w.cls) : ""
            selected: root.ring && root.sel === modelData
            room: Math.max(0, Math.round(b.w - (below ? 0 : 10)))
            visible: opacity > 0 && room >= 60
            opacity: (root.assist ? (w && root.offered(w) ? 1 : 0) : root.labels) * b.o * (root.query !== "" && w !== null && !root.hit(w) ? 0.14 : 1)
            x: Math.round(b.x + (b.w - width) / 2)
            y: Math.round(below ? b.y + b.h + 6 : b.y + b.h - height - 6)
          }
        }

        MouseArea {
          id: pointer
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton
          // Windows sliding under a resting pointer are not a choice.
          property real lx: -1
          property real ly: -1
          cursorShape: root.held && root.held.moved ? Qt.ClosedHandCursor : root.assist ? (root.offerAt(mouseX, mouseY) ? Qt.PointingHandCursor : Qt.ArrowCursor) : root.closeHot || root.railHot ? Qt.PointingHandCursor : root.gripped ? Qt.OpenHandCursor : root.target === 1 && containsMouse && (root.windowAt(mouseX, mouseY) || root.workspaceAt(mouseX, mouseY)) ? Qt.PointingHandCursor : Qt.ArrowCursor
          onPressed: function(m) { root.panStop(); root.press(m.x, m.y) }
          onWheel: function(e) {
            // Qt rounds a finger's small steps to 0 px, but not in angleDelta,
            // which is 12 to a px. Fingers begin and end, a wheel does not. Nor does
            // a pointing stick, but like fingers it has those 12, and a wheel has less.
            var x = e.angleDelta.x, y = e.angleDelta.y
            var m = Math.max(Math.abs(x), Math.abs(y)), px = Math.max(Math.abs(e.pixelDelta.x), Math.abs(e.pixelDelta.y))
            var f = e.phase !== Qt.NoScrollPhase || m < 14 || (px > 0 && m >= 12 * (px - 0.6))
            var z = f ? 12 * (root.desktop && root.desktop.scrollFactor || 1) : 1
            if (!f) root.scroll(x, y, false)
            else root.fingers(x / z, y / z * (root.desktop && root.desktop.naturalScroll === false ? -1 : 1), e.phase === Qt.ScrollEnd)
          }
          onPositionChanged: function(m) {
            if (m.x === lx && m.y === ly) return
            var first = lx < 0
            lx = m.x; ly = m.y
            if (root.spent && Math.hypot(m.x - root.spent.x, m.y - root.spent.y) >= 8) root.spent = null
            if (!first) root.drag(m.x, m.y)
          }
          onReleased: function(m) { root.lift(m.x, m.y) }
          onCanceled: root.cancelDrag()
        }

        Item {
          // the rail: every number there is. Bright is in use, with a tick for each
          // window; faint is free, and gets an outline while there is something to drop.
          id: railBox
          // (above what is held, in any case)
          readonly property var r: root.rail
          readonly property bool taking: root.held !== null && root.held.moved === true
          readonly property int aimed: root.held && root.held.rail ? root.held.rail : root.railHot
          z: 815
          x: r.x; y: r.y - 10 * (1 - root.labels)
          width: 10 * r.w + 9 * r.gap; height: r.h
          opacity: root.labels
          visible: opacity > 0.01
          RectangularShadow { anchors { fill: parent; margins: -4 } blur: 18; offset.y: 4; color: Qt.rgba(0, 0, 0, 0.16) }
          Rectangle {
            anchors { fill: parent; margins: -4 }
            radius: Style.cornerRadius
            color: Qt.alpha(Commons.Color.background, 0.86)
            border.width: 1
            border.color: Qt.alpha(Commons.Color.foreground, 0.18)
          }
          Rectangle {
            // glides along to the number you are at
            property int last: 1
            readonly property int n: railBox.aimed
            onNChanged: if (n) last = n
            x: (last - railBox.r.base - 1) * (railBox.r.w + railBox.r.gap)
            Behavior on x { enabled: railBox.aimed > 0; NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }
            width: railBox.r.w; height: railBox.r.h
            radius: Style.cornerRadius
            color: railBox.taking ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.12)
            opacity: n ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(70) } }
          }
          Repeater {
            model: 10
            Item {
              id: cell
              required property int index
              readonly property int n: railBox.r.base + index + 1
              readonly property int count: root.on(n).length
              readonly property bool here: n === root.cur
              readonly property bool used: here || count > 0
              readonly property bool own: railBox.taking && root.held.ws === n
              readonly property bool hot: railBox.taking && railBox.aimed === n
              readonly property color ink: hot || (here && !own) ? Commons.Color.background : own ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, used ? 1 : 0.45)
              x: index * (railBox.r.w + railBox.r.gap)
              width: railBox.r.w; height: railBox.r.h
              opacity: root.snap !== null && root.desktop && root.desktop.elsewhere(n) ? 0.3 : 1
              Rectangle {
                anchors.fill: parent
                radius: Style.cornerRadius
                color: cell.here && !cell.hot && !cell.own ? Commons.Color.foreground : "transparent"
                border.width: cell.own ? 2 : 1
                border.color: cell.own ? Commons.Color.accent : railBox.taking && !cell.used && !cell.hot ? Qt.alpha(Commons.Color.foreground, 0.3) : "transparent"
              }
              Text {
                anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: cell.count ? -3 : 0 }
                textFormat: Text.PlainText
                text: Commons.I18n.formatNumber(cell.index + 1)
                color: cell.ink
                font { family: Style.font.family; pixelSize: Style.font.body; bold: cell.used || cell.hot }
              }
              Row {
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 5 }
                spacing: 2
                Repeater {
                  model: Math.min(4, cell.count)
                  Rectangle { width: 5; height: 2; color: cell.ink; opacity: 0.75 }
                }
              }
            }
          }
        }

        Rectangle {
          // The layouts to choose from. Above what is held, as the numbers are.
          id: shelfBox
          readonly property var r: root.shelf
          readonly property var aimed: root.held && root.held.snap || null
          z: 814
          x: r.x; y: r.y - 8 * (1 - opacity)
          width: r.w; height: r.h
          opacity: root.shelved ? 1 : 0
          visible: opacity > 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(root.shelved ? 90 : 60); easing.type: Easing.OutCubic } }
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.background, 0.94)
          border.width: 1
          border.color: Qt.alpha(Commons.Color.foreground, 0.18)
          RectangularShadow { anchors.fill: parent; z: -1; blur: 18; offset.y: 4; color: Qt.rgba(0, 0, 0, 0.16) }
          Repeater {
            model: root.layouts
            Item {
              id: choice
              required property var modelData
              required property int index
              readonly property bool hot: shelfBox.aimed !== null && shelfBox.aimed.layout.name === modelData.name
              x: shelfBox.r.pad + index * (shelfBox.r.tw + shelfBox.r.gap); y: shelfBox.r.pad
              width: shelfBox.r.tw; height: shelfBox.r.th
              Repeater {
                model: Snap.spots(choice.modelData)
                Rectangle {
                  required property var modelData
                  required property int index
                  readonly property bool hot: choice.hot && shelfBox.aimed.spot === index
                  x: modelData.x * choice.width + 1.5; y: modelData.y * choice.height + 1.5
                  width: modelData.w * choice.width - 3; height: modelData.h * choice.height - 3
                  radius: Math.min(Style.cornerRadius, 3)
                  color: hot ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, choice.hot ? 0.2 : 0.1)
                  border.width: 1
                  border.color: hot ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.35)
                }
              }
              Text {
                anchors { top: parent.bottom; topMargin: Style.space(5); horizontalCenter: parent.horizontalCenter }
                width: parent.width + shelfBox.r.gap - 4
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: strings.t("snap." + choice.modelData.name)
                color: Qt.alpha(Commons.Color.foreground, choice.hot ? 1 : 0.7)
                font { family: Style.font.family; pixelSize: Style.font.bodySmall }
              }
            }
          }
        }

        Repeater {
          // the spots of that layout that are still to be filled
          model: root.assist ? Snap.spots(root.assist.layout) : []
          Rectangle {
            id: room
            required property var modelData
            required property int index
            readonly property bool next: root.assist !== null && root.assist.next === index
            readonly property var b: Snap.box(modelData, panel.area, root.gapsOut)
            z: 90
            x: b.x; y: b.y; width: b.w; height: b.h
            visible: root.assist !== null && !root.assist.who[index] && root.assist.next >= 0
            radius: Style.cornerRadius
            color: Qt.alpha(Commons.Color.background, next ? 0.72 : 0.3)
            border.width: next ? 2 : 1
            border.color: next ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.4)
            Text {
              visible: room.next
              anchors { top: parent.top; topMargin: 20; horizontalCenter: parent.horizontalCenter }
              width: Math.min(implicitWidth, parent.width - 24)
              elide: Text.ElideRight
              textFormat: Text.PlainText
              text: strings.t("snap.pick")
              color: Commons.Color.foreground
              font { family: Style.font.family; pixelSize: Style.font.title; bold: true }
            }
            Text {
              visible: room.next
              anchors { bottom: parent.bottom; bottomMargin: 18; horizontalCenter: parent.horizontalCenter }
              width: Math.min(implicitWidth, parent.width - 24)
              elide: Text.ElideRight
              textFormat: Text.PlainText
              text: strings.t(root.assist && root.others().length ? "snap.others" : "snap.empty")
              color: Qt.alpha(Commons.Color.foreground, 0.7)
              font { family: Style.font.family; pixelSize: Style.font.body }
            }
          }
        }

        Rectangle {
          // where the row will be, for the first one
          id: rowPlace
          readonly property bool wanted: root.lowering && !root.on(Layout.DOWN).length
          readonly property bool hot: wanted && root.held.over === Layout.DOWN
          z: 90
          x: panel.area.x + (panel.area.w - width) / 2
          y: panel.area.y + panel.area.h - height - 18
          width: Style.space(340); height: Style.space(42)
          visible: opacity > 0
          opacity: wanted ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
          radius: Style.cornerRadius
          color: Qt.alpha(Commons.Color.background, 0.86)
          border.width: hot ? 3 : 1
          border.color: hot ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.4)
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("minimized.drop")
            color: rowPlace.hot ? Commons.Color.accent : Commons.Color.foreground
            font { family: Style.font.family; pixelSize: Style.font.body; bold: true }
          }
        }

        BorderSurface {
          z: 950
          readonly property bool found: root.wins.some(root.hit)
          x: panel.area.x + (panel.area.w - width) / 2
          y: panel.area.y + panel.area.h - height - 18
          width: Style.space(340)
          height: Style.space(42)
          opacity: Math.max(root.labels, root.assist && root.query ? 1 : 0) * (1 - rowPlace.opacity)
          visible: opacity > 0
          radius: Style.cornerRadius
          color: root.query ? Commons.Color.menu.background : "transparent"
          borderSpec: root.query ? Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2))) : Border.none()
          Rectangle {
            visible: root.query === ""
            anchors.centerIn: parent
            width: hint.implicitWidth + 20; height: Style.space(26)
            radius: Style.cornerRadius
            color: Qt.alpha(Commons.Color.background, 0.86)
          }
          Text {
            id: hint
            visible: root.query === ""
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: strings.t("find.hint")
            color: Qt.alpha(Commons.Color.foreground, 0.78)
            font { family: Style.font.family; pixelSize: Style.font.body }
          }
          Text {
            visible: root.query !== ""
            x: 16
            width: parent.width - go.width - 44
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root.query + "▏"
            elide: Text.ElideLeft
            color: Commons.Color.menu.text
            font { family: Style.font.family; pixelSize: Style.font.title }
          }
          Text {
            id: go
            visible: root.query !== ""
            anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
            textFormat: Text.PlainText
            text: strings.t(parent.found ? "find.go" : "find.none")
            color: Qt.alpha(Commons.Color.menu.text, 0.7)
            font { family: Style.font.family; pixelSize: Style.font.body }
          }
        }
        Button {
          id: prefsButton
          z: 950
          x: panel.area.x + panel.area.w - width - 26
          y: panel.area.y + panel.area.h - height - 24
          opacity: root.labels
          visible: opacity > 0
          bordered: true
          focusable: false
          enabled: root.assist === null
          background: Commons.Color.background
          text: strings.t("prefs")
          onClicked: root.prefsOpen = !root.prefsOpen
        }
        Preferences {
          z: 960
          prefs: root.prefs
          strings: strings
          x: panel.area.x + panel.area.w - width - 26
          y: prefsButton.y - height - 10 + (root.prefsOpen ? 0 : 6)
          opacity: root.prefsOpen ? 1 : 0
          visible: opacity > 0
          Behavior on opacity { NumberAnimation { duration: Style.duration(root.prefsOpen ? 110 : 80); easing.type: Easing.OutCubic } }
          Behavior on y { NumberAnimation { duration: Style.duration(110); easing.type: Easing.OutCubic } }
          onPicked: function(key, value) { root.choose(key, value) }
        }
      }
    }
  }
}
