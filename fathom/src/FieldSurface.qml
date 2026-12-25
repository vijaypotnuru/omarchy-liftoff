// The layer-shell window that carries the field. One surface, on the focused
// monitor only: a surface per output would duplicate every capture.
//
// Changed for Liftoff: its own name, and the keyboard and the pointer stay with
// the desktop until the field is drawn. native/liftoff.lua goes by both. And
// the field closes when its screen is unplugged.

import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
  id: surface

  property var controller: null
  readonly property alias view: view

  visible: controller !== null && controller.opened
  screen: controller ? controller.targetScreen : null
  onClosed: if (surface.controller) surface.controller.cancel()
  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "liftoff-tab"
  WlrLayershell.layer: WlrLayer.Overlay
  readonly property bool revealed: controller !== null && controller.revealed
  // Exclusive only while drawn. Escape, a click, the Alt release and the
  // watchdog all close the field, so the grab cannot outlive a switch.
  WlrLayershell.keyboardFocus: surface.revealed ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
  mask: surface.revealed ? null : nowhere

  Region {
    id: nowhere
  }

  FieldView {
    id: view

    anchors.fill: parent
    controller: surface.controller
  }
}
