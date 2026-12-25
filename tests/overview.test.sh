#!/bin/bash
# tests/overview.test.sh
# The overview, offscreen, with stand-ins for Quickshell and Omarchy that know just enough
# for it, and for the desktop (HyprDesktop.qml) one in the test itself.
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
type Quickshell Quickshell one <<< 'QtObject { property var screens: [{ width: 1600, height: 1000, devicePixelRatio: 1 }]; function env(name) { return "" } function iconPath(name, check) { return "" } }'
type Quickshell DesktopEntries one <<< 'QtObject { function heuristicLookup(name) { return null } }'
type Quickshell Region <<< 'Item {}'
module Quickshell.Io
type Quickshell.Io FileView <<< 'Item { default property var adapter; property string path; property bool printErrors; property bool watchChanges; signal fileChanged(); signal adapterUpdated(); function reload() {} function writeAdapter() {} }'
type Quickshell.Io JsonAdapter <<< 'QtObject {}'
module Quickshell.Wayland
type Quickshell.Wayland WlrKeyboardFocus one <<< 'QtObject { readonly property int none: 0; readonly property int exclusive: 1 }'
module Quickshell.Widgets
type Quickshell.Widgets ClippingRectangle <<< 'Rectangle { clip: true }'
module qs.Commons
type qs.Commons Color one <<< 'QtObject { property color foreground: "#ccd0cf"; property color background: "#171717"; property color accent: "#f25623"; readonly property var menu: ({ background: background, border: accent, text: foreground }) }'
type qs.Commons Style one <<< 'QtObject { property int cornerRadius: 6; property int gapsOut: 5; property bool still: true; readonly property var font: ({ family: "monospace", body: 12, bodySmall: 11, title: 14, iconLarge: 24 }); readonly property var spacing: ({ panelPadding: 14, panelGap: 12, md: 6 }); function space(px) { return px } function duration(ms) { return still ? 0 : ms } }'
type qs.Commons I18n one <<< 'QtObject { function formatNumber(n) { return String(n) } }'
type qs.Commons Border one <<< 'QtObject { function none() { return null } function surfaceSpec() { return null } }'
# A string that is not there is a mistake.
type qs.Commons Translations <<< 'QtObject {
  id: root
  property url directory
  readonly property var kept: ({})
  function t(key) {
    if (!kept.all) { const ask = new XMLHttpRequest(); ask.open("GET", directory + "/en.json", false); ask.send(); kept.all = JSON.parse(ask.responseText) }
    if (!(key in kept.all)) console.error("no such string: " + key)
    return kept.all[key] || ""
  }
}'
module qs.Ui
type qs.Ui OverlayWindow <<< 'Item { property bool shown; property int shownKeyboardFocus; property var mask; property var screen: ({ name: "one" }); property bool backingWindowVisible: shown; property bool strictReady: shown; property bool contentRevealed: shown; function remap() {} anchors.fill: parent }'
type qs.Ui BorderSurface <<< 'Rectangle { property var borderSpec; property real padding }'
type qs.Ui Button <<< 'Rectangle { id: root; property bool bordered; property bool focusable; property color background; property string text; signal clicked(); width: 100; height: 30; color: background; border.width: 1; Text { anchors.centerIn: parent; text: root.text; color: "#ccd0cf" } MouseArea { anchors.fill: parent; onClicked: root.clicked() } }'
type qs.Ui ButtonGroup <<< 'Item { property bool focusable; property var options; property var value; signal changed(var v) }'

cp -r *.qml lib i18n "$work/"
rm "$work/HyprDesktop.qml"
file Wallpaper.qml <<< 'import QtQuick
Item { property url source }'
file fathom/src/Fathom.qml <<< 'import QtQuick
Item { property var desktop; property url wallpaper; property size wallpaperSize; property bool revealed: false; function cancel() {} function told() {} }'
# No stand-in can do these two: an attached property, and a model of another kind.
sed -i -e '/WlrLayershell.namespace:/d' -e 's/ScriptModel { values: \(.*\) }$/(\1)/' \
  -e 's/WlrKeyboardFocus.Exclusive/WlrKeyboardFocus.exclusive/; s/WlrKeyboardFocus.None/WlrKeyboardFocus.none/' "$work/Liftoff.qml"
mkdir "$work/tests"
cp tests/overview.test.qml "$work/tests/tst_overview.qml"
runner=$(command -v qmltestrunner6 || echo /usr/lib/qt6/bin/qmltestrunner)
QML_XHR_ALLOW_FILE_READ=1 QT_QPA_PLATFORM=${QT_QPA_PLATFORM:-offscreen} "$runner" -import "$work/stubs" -input "$work/tests" "$@"
