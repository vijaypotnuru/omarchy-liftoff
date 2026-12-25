// tests/overview.test.sh runs this.
// Snap layouts in the overview: a window dragged up to a layout, and the rest of it filled.

import QtQuick
import QtTest
import qs.Commons
import "../lib/Snap.js" as Snap
import "../lib/Layout.js" as Layout
import ".."

TestCase {
  id: test
  name: "Overview"
  when: windowShown
  visible: true
  width: 1600; height: 1000

  readonly property var room: ({ x: 0, y: 26, w: 1600, h: 974 })

  // In place of HyprDesktop.qml: it does what it is asked at once, and says so a moment later.
  Item {
    id: hypr
    property int borderSize: 2
    property real scrollFactor: 1
    property bool naturalScroll: true
    property bool fullscreen: false
    property bool watching: false
    property var parting: ({})
    property string kind: "any"
    property var wins: []
    property int cur: 1
    property var asked: []   // every arrange(), as [workspace, plan, away, to]
    property string focused: ""
    signal changed()
    signal went(int n)
    readonly property Component picture: Component {
      Rectangle {
        property string windowId: ""
        property bool live
        readonly property bool ready: true
        function renew() {}
        readonly property var is: hypr.wins.find(w => w.id === windowId)
        color: is ? is.tint : "gray"
        Text { anchors.centerIn: parent; text: parent.is ? parent.is.title : ""; color: "white"; font.pixelSize: 48 }
      }
    }
    Timer { id: soon; interval: 10; onTriggered: hypr.changed() }
    function refresh() { soon.restart() }
    function snapshot() {
      const ids = [...new Set([cur, ...wins.map(w => w.ws).filter(n => n > 0)])].sort((a, b) => a - b)
      return { monitor: "one", at: { x: 0, y: 0 }, w: 1600, h: 1000, area: test.room, cur: cur, ids: ids, wins: wins.map(w => Object.assign({}, w)) }
    }
    function used() { return snapshot().ids }
    function freeWorkspace(n) { for (let i = 1; i <= 10; i++) if (!used().includes(i)) return i; return 0 }
    function halves(n) { return kind }
    function snaps(n) { return kind }
    function elsewhere(n) { return false }
    function setOpen() {}
    function dropFocus() {}
    function focusWindow(id) { focused = id; const w = wins.find(w => w.id === id); if (w && w.ws > 0) cur = w.ws }
    function focusWorkspace(n) { cur = n }
    function moveWindow(id, n) { asked.push(["move", id, n]); put(id, { ws: n }) }
    function insertWorkspace(moves, id, n) { asked.push(["insert", id, n]); put(id, { ws: n }) }
    function put(id, how) { wins = wins.map(w => w.id === id ? Object.assign({}, w, how) : w) }
    function arrange(n, area, plan, away, to) {
      asked.push([n, plan, away, to])
      away.forEach(id => put(id, { ws: to }))
      plan.all.forEach(id => { const b = Snap.box(plan.at[id], { x: 0, y: 0, w: area.w, h: area.h }, 10); put(id, { ws: n, floating: false, x: b.x, y: b.y, w: b.w, h: b.h }) })
      refresh()
    }
  }

  Component { id: liftoff; Liftoff { desktop: hypr; anchors.fill: parent } }
  property var it: null

  function window(id, ws, x, y, w, h, order, more) {
    return Object.assign({ id: id, ws: ws, title: id, cls: id, x: x, y: y, w: w, h: h, floating: false, full: false, order: order, tint: ["#2b6777", "#8a4f7d", "#5b7553", "#8c6a2f", "#4d5b8c"][order % 5] }, more || {})
  }
  // Workspace 1, on the screen, has a browser, an editor and a terminal; 2 has notes, and mail is minimized.
  function init() {
    failOnWarning(/.?/)
    hypr.kind = "any"; hypr.cur = 1; hypr.asked = []; hypr.focused = ""
    hypr.wins = [window("browser", 1, 10, 10, 785, 954, 0), window("editor", 1, 805, 10, 785, 472, 1), window("terminal", 1, 805, 492, 785, 472, 2),
      window("notes", 2, 10, 10, 1580, 954, 3), window("mail", Layout.DOWN, 200, 100, 900, 700, 4)]
  }
  function open(wins, view) {
    if (wins) hypr.wins = wins
    it = createTemporaryObject(liftoff, test)
    if (view) it.choose("view", view)
    it.open()
    tryVerify(() => it.p === 1 && it.revealed, 2000, "it opens")
    wait(30)
  }
  function middle(id) { const b = it.box("w" + id); return { x: b.x + b.w / 2, y: b.y + b.h / 2 } }
  // Where a spot is on the shelf, once that is up.
  function spot(name, i) {
    const s = it.shelf, n = it.layouts.findIndex(l => l.name === name), q = Snap.spots(it.layouts[n])[i]
    return { x: s.x + s.pad + n * (s.tw + s.gap) + (q.x + q.w / 2) * s.tw, y: s.y + s.pad + (q.y + q.h / 2) * s.th }
  }
  function drag(from, to) {
    mouseMove(test, from.x, from.y); mousePress(test, from.x, from.y)
    for (let i = 1; i <= 10; i++) mouseMove(test, from.x + (to.x - from.x) * i / 10, from.y + (to.y - from.y) * i / 10, 4)
  }
  function drop(at) { mouseRelease(test, at.x, at.y) }
  function snap(id, name, i) {
    drag(middle(id), { x: 800, y: 76 })
    verify(it.shelved, "the layouts come up near the top")
    const at = spot(name, i)
    mouseMove(test, at.x, at.y); wait(30)
    compare(it.held.snap.layout.name, name); compare(it.held.snap.spot, i)
    drop(at); wait(40)
  }
  function click(id) { const at = middle(id); mouseMove(test, at.x, at.y); mouseClick(test, at.x, at.y); wait(40) }
  function last() { return hypr.asked[hypr.asked.length - 1] }
  function where(id) { const w = hypr.wins.find(w => w.id === id); return [w.ws, w.x, w.y, w.w, w.h].map(Math.round).join(" ") }
  function closed() { tryVerify(() => !it.shown, 2000, "back on the desktop"); compare(it.assist, null) }

  function test_01_halves_as_in_the_wireframe() {
    open(); snap("browser", "halves", 0)
    verify(it.assist !== null, "the other side is to be filled"); compare(it.assist.next, 1)
    compare(where("browser"), "1 10 10 785 954")
    compare(it.offers().map(w => w.id).join(), "editor,terminal,notes,mail", "those of this workspace first, minimized ones last")
    const b = Snap.box(Snap.spots(it.assist.layout)[1], room, 10)
    for (const w of it.offers()) { const r = it.box("w" + w.id); verify(r.o === 1 && r.x > b.x && r.y > b.y + 40 && r.x + r.w < b.x + b.w && r.y + r.h < b.y + b.h - 40, w.id + " is in the empty half") }
    compare(it.box("wbrowser").x, 10); compare(it.box("wbrowser").w, 785, "as large as it is on the desktop")
    click("editor"); closed()
    compare(where("browser"), "1 10 10 785 954"); compare(where("editor"), "1 805 10 785 954"); compare(where("terminal")[0], "3", "the one without a spot moved out")
    compare(hypr.cur, 1); compare(hypr.focused, "browser")
  }
  function test_02_escape_leaves_it_to_the_others_or_empty() {
    open(); snap("browser", "wide", 0); keyClick(Qt.Key_Escape); closed()
    compare(hypr.asked.length, 1); compare(last()[2].length, 0, "nothing moves out"); compare(last()[1].free.r, 0)
    compare(hypr.wins.filter(w => w.ws === 1).length, 3)
    open([window("browser", 1, 10, 10, 1580, 954, 0), window("notes", 2, 10, 10, 1580, 954, 1)]); snap("browser", "wide", 0)
    verify(Math.abs(last()[1].free.r - 1 / 3) < 1e-9, "a third stays empty"); keyClick(Qt.Key_Escape); closed()
    compare(where("notes"), "2 10 10 1580 954")
  }
  function test_03_with_nothing_else_open_there_is_nothing_to_ask() {
    open([window("browser", 1, 10, 10, 1580, 954, 0)]); snap("browser", "halves", 1); closed()
    compare(where("browser"), "1 805 10 785 954"); compare(last()[1].free.l, 0.5)
  }
  function test_04_quarters_one_after_the_other() {
    open(); snap("terminal", "quarters", 3); compare(it.assist.next, 1)
    click("browser"); compare(it.assist.next, 0); click("notes"); compare(it.assist.next, 2); click("mail"); closed()
    compare(where("terminal"), "1 805 492 785 472"); compare(where("browser"), "1 805 10 785 472"); compare(where("notes"), "1 10 10 785 472"); compare(where("mail"), "1 10 492 785 472")
    compare(where("editor")[0], "2", "on the workspace that came free")
  }
  function test_05_keyboard() {
    open(); snap("browser", "thirds", 1); compare(it.assist.next, 0); compare(it.sel, "editor"); verify(it.ring)
    keyClick(Qt.Key_Right); compare(it.sel, "terminal"); keyClick(Qt.Key_Return); wait(40)
    compare(it.assist.next, 2); compare(it.assist.who.join(), "terminal,browser,")
    keyClick("n"); keyClick("o"); compare(it.sel, "notes"); keyClick(Qt.Key_Escape); compare(it.query, ""); verify(it.assist !== null, "the first Esc clears what was typed")
    keyClick("3"); compare(it.query, "3", "numbers do not lead away"); keyClick(Qt.Key_Backspace)
    keyClick("n"); keyClick("o"); keyClick(Qt.Key_Return); closed()
    compare(hypr.wins.filter(w => w.ws === 1).map(w => w.id).join(), "browser,terminal,notes")
  }
  function test_06_the_numbers_and_the_workspaces_still_take_a_window() {
    open(); drag(middle("browser"), { x: 800, y: 76 }); verify(it.shelved)
    const r = it.rail, at = { x: r.x + 6 * (r.w + r.gap) + r.w / 2, y: r.y + r.h / 2 }
    mouseMove(test, at.x, at.y, 20); compare(it.held.rail, 7); compare(it.held.snap, null); drop(at); wait(40)
    compare(it.assist, null); compare(hypr.asked.map(a => a[0]).join(), "insert"); compare(where("browser")[0], "7")
    it.leave(); tryVerify(() => !it.shown, 2000)
    init(); open(); const from = middle("editor"), to = middle("notes"); drag(from, { x: 800, y: 76 }); verify(it.shelved)
    mouseMove(test, to.x, to.y); mouseMove(test, to.x, to.y + 1, 20); verify(!it.shelved, "below it is gone again"); compare(it.held.over, 2); drop(to); wait(40)
    compare(hypr.asked.map(a => a[0]).join(), "move"); compare(where("editor")[0], "2")
  }
  function test_07_where_there_are_none() {
    hypr.kind = ""; open(); drag(middle("browser"), { x: 800, y: 76 }); verify(!it.shelved, "without the native plugin, or in another layout"); keyClick(Qt.Key_Escape); drop({ x: 800, y: 76 })
    it.leave(); tryVerify(() => !it.shown, 2000)
    hypr.kind = "long"; open(); drag(middle("browser"), { x: 800, y: 76 }); compare(it.layouts.map(l => l.name).join(), "halves,wide,thirds,quarters"); drop({ x: 5, y: 76 })
  }
  function test_08_a_minimized_window_comes_here_and_one_from_elsewhere_stays_there() {
    open(); snap("mail", "halves", 1); compare(it.assist.ws, 1); compare(where("mail"), "1 805 10 785 954"); keyClick(Qt.Key_Escape); closed()
    init(); open(); snap("notes", "halves", 0); compare(it.assist.ws, 2); click("mail"); closed(); compare(hypr.cur, 2); compare(where("mail"), "2 805 10 785 954")
  }
  function test_09_a_window_that_closes_meanwhile() {
    open(); snap("browser", "thirds", 0); hypr.wins = hypr.wins.filter(w => w.id !== "editor"); hypr.changed(); wait(30)
    compare(it.offers().map(w => w.id).join(), "terminal,notes,mail"); compare(it.sel, "terminal")
    hypr.wins = hypr.wins.filter(w => w.id !== "browser"); hypr.changed(); closed()
  }
  function test_10_a_click_beside_them_is_done_one_on_a_placed_window_is_nothing() {
    open(); snap("browser", "halves", 0); mouseClick(test, 400, 500); wait(20); verify(it.assist !== null)
    mouseClick(test, 1200, 60); closed()
  }
  function test_11_strip_and_spread() {
    open(null, "strip"); snap("editor", "halves", 1); click("terminal"); closed(); compare(where("terminal"), "1 10 10 785 954"); compare(where("browser")[0], "3")
    init(); open(null, "spread"); drag(middle("browser"), { x: 800, y: 76 }); verify(!it.shelved, "nothing is dragged there"); drop({ x: 800, y: 76 })
  }
  function test_12_all_ten_in_use() {
    open([...hypr.wins, ...[3, 4, 5, 6, 7, 8, 9, 10].map(n => window("w" + n, n, 10, 10, 1580, 954, 5 + n))])
    snap("browser", "halves", 0); click("editor"); closed()
    compare(last()[2].length, 0); compare(hypr.wins.filter(w => w.ws === 1).length, 3, "with nowhere to go it shares the last spot")
  }
}
