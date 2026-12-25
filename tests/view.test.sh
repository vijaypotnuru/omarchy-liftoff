#!/bin/bash
# tests/view.test.sh
# What Alt + Tab shows (fathom/), offscreen, with stand-ins for Quickshell and Omarchy that
# know just enough for it. The window it is in is swapped for a plain item.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

file() { mkdir -p "$(dirname "$work/$1")"; cat > "$work/$1"; }
module() { printf 'module %s\n' "$1" | file "stubs/${1//.//}/qmldir"; }
# one of a module's types: name, whether there is only one, and what is in it
type() {
  local dir="$work/stubs/${1//.//}" name=$2 only=${3:-}
  { [[ $only ]] && echo "pragma Singleton"; echo "import QtQuick"; cat; } > "$dir/$name.qml"
  echo "${only:+singleton }$name 1.0 $name.qml" >> "$dir/qmldir"
}
module Quickshell
type Quickshell Quickshell one <<< 'QtObject { property var screens: [{ name: "one" }, { name: "two" }]; function env(name) { return "" } function iconPath(name, check) { return "" } }'
type Quickshell DesktopEntries one <<< 'QtObject { property var applications: null; function heuristicLookup(name) { return null } }'
module Quickshell.Hyprland
type Quickshell.Hyprland Hyprland one <<< 'QtObject {
  property var toplevels: ({ values: [] })
  property var monitors: ({ values: [] })
  property var activeToplevel: null
  property var focusedMonitor: null
  signal rawEvent(var event)
  function refreshToplevels() {}
  function dispatch(what) { throw new Error("only native/liftoff.lua switches, not: " + what) }
}'
module Quickshell.Wayland
type Quickshell.Wayland ScreencopyView <<< 'Item { property var captureSource: null; property bool live; property bool paintCursor; readonly property bool hasContent: !!captureSource; readonly property size sourceSize: hasContent ? Qt.size(1100, 700) : Qt.size(0, 0) }'
module Quickshell.Widgets
type Quickshell.Widgets ClippingRectangle <<< 'Rectangle { clip: true }'
module qs.Commons
type qs.Commons Color one <<< 'QtObject { function pick(key, fallback) { return fallback } property color foreground: "#ccd0cf"; property color background: "#171717"; property color accent: "#f25623"; property color urgent: "#e0463a" }'
type qs.Commons Style one <<< 'QtObject { property int cornerRadius: 7; property int normalBorderWidth: 1; property real fontScale: 1; readonly property var font: ({ family: "monospace" }); property bool still; function duration(ms) { return still ? 0 : ms } }'
type qs.Commons Translations <<< 'QtObject { property var directory; property var strings: ({}); function t(key, fallback) { return fallback } function tn(key, count, fallback) { return fallback } }'

cp -r fathom/src fathom/i18n "$work/"
file src/FieldSurface.qml <<< 'import QtQuick
Item {
  property var controller: null
  readonly property alias view: view
  width: 800; height: 600
  visible: controller !== null && controller.opened
  FieldView { id: view; anchors.fill: parent; controller: parent.controller }
}'
mkdir "$work/tests"
cp tests/view.test.qml "$work/tests/tst_view.qml"
runner=$(command -v qmltestrunner6 || echo /usr/lib/qt6/bin/qmltestrunner)
QT_QPA_PLATFORM=offscreen "$runner" -import "$work/stubs" -input "$work/tests" "$@"
