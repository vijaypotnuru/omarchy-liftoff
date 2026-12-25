// tests/view.test.sh runs this.
// What Alt + Tab shows: Fathom's view, which here does what native/liftoff.lua says.

import QtQuick
import QtTest
import Quickshell.Hyprland
import qs.Commons
import "../src"

TestCase {
  id: test
  name: "View"
  when: windowShown
  visible: true
  width: 800; height: 600

  // In place of HyprDesktop.qml. What the view has to say goes through here.
  QtObject {
    id: hypr
    readonly property string tray: "special:minimized"
    property var heard: []
    function plain(address) { return String(address).replace(/^0x/, "") }
    function windows() { return Hyprland.toplevels.values }
    function refresh() {}
    function here(turn) { heard.push("here " + turn) }
    function over(turn) { heard.push("over " + turn) }
    function land(turn, id) { heard.push("land " + turn + " " + id) }
  }
  function heard() { const all = hypr.heard.join(", "); hypr.heard = []; return all }

  Component { id: fathom; Fathom { desktop: hypr } }
  property var it: null

  function window(address, used, workspace, more) {
    const name = typeof workspace === "string" ? workspace : String(workspace)
    return Object.assign({
      address: address, title: "Window " + address, wayland: { appId: "app-" + address },
      workspace: { id: typeof workspace === "string" ? -98 : workspace, name: name },
      lastIpcObject: { focusHistoryID: used, at: [10, 10], size: [1100, 700], floating: true }
    }, more || {})
  }
  // Workspace 1 is on the screen, and a1 in use.
  function init() {
    const all = [window("a1", 0, 1), window("b2", 1, 2), window("c3", 2, 1), window("d4", 3, 2), window("e5", 4, "special:minimized")]
    Hyprland.toplevels = { values: all }
    Hyprland.activeToplevel = all[0]
    Hyprland.focusedMonitor = { name: "two" }
    Hyprland.monitors = { values: [{ name: "two", width: 1920, height: 1080, scale: 1, x: 0, y: 0, activeWorkspace: { id: 1, name: "1" } }] }
    Style.still = false
    it = createTemporaryObject(fathom, test)
    wait(0) // it takes in what is open, in the order that was used
    heard()
  }

  // As native/liftoff.lua does it.
  function press(turn, at, all) {
    it.told(turn, "list", all || ["a1", "b2", "c3", "d4", "e5"])
    it.told(turn, "ready", [at || "b2"])
  }
  function hold(turn, at, all) { press(turn, at, all); it.told(turn, "show", [at || "b2"]); wait(0) }
  function front() { return it.selectedEntry ? it.selectedEntry.address : "" }
  function order() { return it.order.map(function(i) { return it.field[i].address }).join(" ") }
  function shows(text, item) {
    item = item || it.fieldView
    if (!item.visible) return false
    if (item.text !== undefined && String(item.text).indexOf(text) !== -1) return true
    for (let i = 0; i < item.children.length; i++) if (shows(text, item.children[i])) return true
    return false
  }

  function test_01_a_quick_tap_shows_nothing_and_says_nothing() {
    press(7)
    verify(it.opened); verify(!it.revealed); compare(it.fieldView.opacity, 0); compare(front(), "b2")
    it.told(7, "tap", [])
    verify(!it.opened); compare(heard(), "")
  }
  function test_02_held_it_comes_up_and_says_so_once() {
    press(7); it.told(7, "show", ["c3"])
    verify(it.revealed); compare(front(), "c3"); compare(it.cameraSlot, 2, "and starts out there")
    compare(heard(), "here 7")
    it.told(7, "next", []); verify(it.cameraSlot < 3, "from there on it glides"); tryCompare(it, "cameraSlot", 3)
    tryCompare(it.fieldView, "opacity", 1)
    compare(String(it.targetScreen.name), "two")
  }
  function test_03_tab_goes_on_and_round() {
    hold(7, "d4"); heard()
    it.told(7, "next", []); compare(front(), "e5"); it.told(7, "next", []); compare(front(), "a1")
    it.told(7, "prev", []); it.told(7, "prev", []); compare(front(), "d4"); compare(heard(), "")
  }
  function test_04_letting_go_picks_the_one_in_front() {
    hold(7); it.told(7, "next", []); heard()
    it.told(7, "go", []); verify(!it.opened); compare(heard(), "land 7 c3")
    it.told(7, "go", []); compare(heard(), "")
  }
  function test_05_the_windows_and_their_order_are_as_told() {
    it.told(7, "list", ["c3", "a1"]); it.told(7, "list", ["e5"]); it.told(7, "ready", ["a1"])
    compare(order(), "c3 a1 e5"); compare(front(), "a1")
    compare(it.field.map(function(e) { return e.index }), [0, 1, 2])
    press(8); compare(order(), "a1 b2 c3 d4 e5", "nothing is left from before"); compare(it.turn, 8)
  }
  function test_06_one_the_shell_does_not_know_is_left_out() {
    hold(7, "f6", ["a1", "f6", "c3"]); compare(order(), "a1 c3"); verify(front() !== "")
    it.told(7, "go", []); heard()
    hold(8, "f6", ["f6"]); verify(!it.opened); compare(heard(), "")
    hold(9); heard(); press(10, "f6", ["f6"]); verify(!it.opened, "nor is the last one still up")
  }
  function test_07_what_is_about_another_turn_changes_nothing() {
    hold(7); heard()
    it.told(6, "next", []); it.told(6, "go", []); it.told(6, "tap", []); it.told(8, "show", ["d4"])
    verify(it.opened); compare(front(), "b2"); compare(heard(), "")
    it.cancel(); heard()
    it.told(7, "show", ["b2"]); verify(!it.opened); compare(heard(), "")
  }
  function test_08_all_at_once_after_the_shell_was_busy_nothing_is_seen() {
    press(7); it.told(7, "show", ["b2"]); it.told(7, "next", []); it.told(7, "tap", [])
    verify(!it.opened); compare(it.fieldView.opacity, 0); wait(50); verify(!it.opened); compare(heard(), "here 7")
  }
  function test_09_closed_without_a_pick_it_says_that_it_is_over() {
    hold(7); heard(); keyPress(Qt.Key_Escape); verify(!it.opened); compare(heard(), "over 7")
    hold(8); heard(); mouseClick(it.fieldView, 3, 3); verify(!it.opened); compare(heard(), "over 8")
    hold(9); heard(); it.setFilter("nothing like it"); it.told(9, "go", []); verify(!it.opened); compare(heard(), "over 9")
    hold(10); heard(); findChild(it, "watchdog").triggered(); verify(!it.opened); compare(heard(), "over 10")
  }
  function test_10_picked_by_hand() {
    hold(7); heard(); keyPress(Qt.Key_Down); keyPress(Qt.Key_Return); compare(heard(), "land 7 c3"); verify(!it.opened)
    hold(8); heard(); wait(30); const card = it.fieldView.planeAt(2); mouseClick(card, card.width - 5, 5)
    tryCompare(it, "opened", false); compare(heard(), "land 8 c3")
  }
  function test_11_space_keeps_it_open() {
    hold(7); heard(); keyPress(Qt.Key_Space, Qt.AltModifier)
    it.told(7, "go", []); verify(it.opened); compare(heard(), "")
    it.told(8, "join", []); compare(heard(), "here 8")
    it.told(8, "next", []); compare(front(), "c3"); it.told(8, "go", []); verify(it.opened)
    keyPress(Qt.Key_Return); compare(heard(), "land 8 c3")
  }
  function test_19_a_missed_alt_does_not_leave_it_up_for_good() {
    const late = findChild(it, "watchdog")
    press(7); verify(!late.running, "not seen yet, it goes with the tap")
    it.told(7, "show", ["b2"]); verify(late.running); compare(late.interval, 15000)
    it.setFilter("no such window"); late.stop(); it.told(7, "next", []); verify(late.running, "whatever Tab comes to")
    keyPress(Qt.Key_Escape); keyPress(Qt.Key_Space); verify(!late.running); verify(it.opened)
    it.told(8, "join", []); it.told(8, "next", []); verify(!late.running, "kept open, it stays")
    it.cancel(); verify(!late.running)
  }
  // What a mouse wheel sends, and Qt by a quarter turn while Alt is down.
  function test_20_the_wheel() {
    const at = it.fieldView, roll = (x, y, keys) => mouseWheel(at, 20, 20, x, y, Qt.NoButton, keys || Qt.NoModifier)
    hold(7, "b2"); roll(-120, 0, Qt.AltModifier); compare(front(), "c3", "down, with Alt: deeper")
    roll(120, 0, Qt.AltModifier); compare(front(), "b2"); roll(0, -120, Qt.AltModifier); compare(front(), "e5", "sideways: the next workspace")
    roll(0, 120, Qt.AltModifier); compare(front(), "b2", "and back")
    keyPress(Qt.Key_Home); keyPress(Qt.Key_Space); roll(0, -120); compare(front(), "b2", "kept open, without Alt"); roll(0, 120); compare(front(), "a1")
    roll(-120, 0); compare(front(), "b2"); roll(-120, 0); compare(front(), "e5"); roll(120, 0); compare(front(), "b2")
  }
  // Under Wayland a wheel has pixels as well, 15 to a notch. Fingers have more of them for the
  // same angle, and a beginning and an end; a pointing stick has only the former.
  function test_21_a_notch_is_one_window_and_so_are_60_pixels_of_fingers() {
    const roll = (angle, pixel, phase) => it.fieldView.rolled({ angleDelta: Qt.point(0, angle), pixelDelta: Qt.point(0, pixel), phase: phase, modifiers: Qt.NoModifier })
    hold(7, "a1"); roll(-120, -15, Qt.NoScrollPhase); compare(front(), "b2"); roll(-240, -30, Qt.NoScrollPhase); compare(front(), "d4")
    roll(360, 30, Qt.ScrollUpdate); compare(front(), "d4"); roll(360, 30, Qt.ScrollUpdate); compare(front(), "c3")
    roll(360, 30, Qt.NoScrollPhase); compare(front(), "c3"); roll(360, 30, Qt.NoScrollPhase); compare(front(), "b2")
  }
  // Hyprland read its config again right then, and nobody knows of this turn any more.
  function test_22_called_for_and_then_forgotten() {
    press(7); wait(600); verify(it.opened, "it can take a moment")
    tryVerify(() => !it.opened, 1500, "but it does not stand by for good, with its pictures running"); compare(heard(), "")
    hold(8); wait(1300); verify(it.opened, "once seen it stays")
  }
  function test_12_asked_to_go_on_when_it_is_gone() {
    it.told(8, "join", []); it.told(8, "next", []); compare(heard(), "over 8"); verify(!it.opened)
  }
  function test_13_joined_while_alt_is_held_letting_go_picks() {
    hold(7); heard(); it.told(8, "join", []); it.told(8, "go", []); compare(heard(), "here 8, land 8 b2")
  }
  function test_14_a_window_that_closes_goes_from_it() {
    hold(7); heard()
    Hyprland.rawEvent({ name: "closewindow", data: "b2" }); compare(order(), "a1 c3 d4 e5"); compare(front(), "c3")
    for (const id of ["a1", "c3", "d4", "e5"]) Hyprland.rawEvent({ name: "closewindow", data: id })
    verify(!it.opened); compare(heard(), "over 7")
  }
  function test_15_a_minimized_one_is_called_that() {
    hold(7, "e5"); verify(shows("·  minimized")); verify(!shows("scratchpad"))
    it.told(7, "next", []); verify(!shows("·  minimized")); verify(shows("workspace 1"))
  }
  function test_16_only_a_window_in_use_is_called_focused() {
    hold(7, "a1"); verify(shows("focused")); it.cancel()
    // The one used last is on workspace 1, and an empty one is on the screen.
    Hyprland.monitors.values[0].activeWorkspace = { id: 5, name: "5" }
    hold(8, "a1"); verify(!shows("focused")); verify(shows("just now"))
  }
  function test_17_the_wallpaper_is_the_picture_the_overview_has() {
    it.wallpaper = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVQI12P4z8AAAAMBAQAY3Y2wAAAAAElFTkSuQmCC"
    it.wallpaperSize = Qt.size(1920, 1080)
    const image = it.fieldView.wallpaperImage
    compare(String(image.source), "", "and it lets go of it when closed")
    hold(7); compare(String(image.source), String(it.wallpaper)); compare(image.sourceSize, Qt.size(1920, 1080)); verify(image.cache)
    tryCompare(image, "opacity", 1)
  }
  function test_18_without_animations_everything_is_there_at_once() {
    Style.still = true
    hold(7); compare(it.fieldView.opacity, 1); it.told(7, "next", []); wait(20); compare(it.cameraSlot, 2)
  }
}
