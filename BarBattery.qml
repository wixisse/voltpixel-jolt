import QtQuick

// The battery mark in the bar: the panel's cell meter shrunk to a handful of
// pixels, with every stroke a whole number of pixels so nothing is ever scaled
// into a blur. Four thick cells read as the vertical lines of the hero gauge.
// The last lit cell pulses while charging, and the whole mark turns to the
// warning color when the level is critical.
Item {
  id: root

  property real percent: 0
  property bool charging: false
  property bool critical: false
  property color foreground: "white"
  property color accent: "white"
  property color warning: "white"

  readonly property int cells: 4
  readonly property int lit: Math.min(root.cells,
    Math.max(0, Math.ceil(Math.min(100, Math.max(0, root.percent)) / 100 * root.cells)))
  readonly property color fillColor: root.critical ? root.warning
    : (root.charging ? root.accent : root.foreground)
  property real pulse: 1

  implicitWidth: 36
  implicitHeight: 16

  // Shell, two pixels of ink, square corners.
  Rectangle {
    x: 0
    y: 0
    width: 33
    height: 16
    color: "transparent"
    radius: 0
    border.width: 2
    border.color: root.foreground
  }

  // Terminal, proud of the shell in the same two-pixel stroke.
  Rectangle {
    x: 33
    y: 5
    width: 3
    height: 6
    color: root.foreground
  }

  // Four cells of four by eight, three pixels apart: the lines of the gauge.
  Repeater {
    model: root.cells

    Rectangle {
      required property int index
      x: 4 + index * 7
      y: 4
      width: 4
      height: 8
      radius: 0
      color: index < root.lit ? root.fillColor : "transparent"
      opacity: index < root.lit && index === root.lit - 1 ? root.pulse : 1
    }
  }

  SequentialAnimation on pulse {
    running: root.charging || root.critical
    loops: Animation.Infinite
    alwaysRunToEnd: true
    NumberAnimation { from: 1; to: 0.3; duration: root.critical ? 450 : 700; easing.type: Easing.InOutQuad }
    NumberAnimation { from: 0.3; to: 1; duration: root.critical ? 450 : 700; easing.type: Easing.InOutQuad }
  }
}
