import QtQuick

// The battery mark in the bar: the panel's cell meter shrunk to a handful of
// pixels, with every stroke a whole number of pixels so nothing is ever scaled
// into a blur. Four thick cells read as the vertical lines of the hero gauge.
// Cells take the level's colour, the leading cell breathes, and while charging
// a highlight chases across the lit cells.
Item {
  id: root

  property real percent: 0
  property bool charging: false
  property bool critical: false
  property color foreground: "white"
  property color accent: "white"
  property color warning: "#e85d5d"

  readonly property int cells: 4
  readonly property int lit: Math.min(root.cells,
    Math.max(0, Math.ceil(Math.min(100, Math.max(0, root.percent)) / 100 * root.cells)))

  // Healthy green, amber, orange, then the theme's urgent colour.
  readonly property color levelColor: {
    if (root.percent <= 15) return root.warning
    if (root.percent <= 35) return "#e8a15a"
    if (root.percent <= 65) return "#d8b268"
    return "#8bc06a"
  }
  readonly property color fillColor: root.charging ? root.accent : root.levelColor
  readonly property color strokeColor: root.critical ? root.warning : root.foreground

  property real breath: 1
  property real chase: 0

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
    border.color: root.strokeColor

    Behavior on border.color { ColorAnimation { duration: 220 } }
  }

  // Terminal, proud of the shell in the same two-pixel stroke.
  Rectangle {
    x: 33
    y: 5
    width: 3
    height: 6
    color: root.strokeColor

    Behavior on color { ColorAnimation { duration: 220 } }
  }

  // Four cells of four by eight, three pixels apart: the lines of the gauge.
  Repeater {
    model: root.cells

    Rectangle {
      required property int index

      readonly property bool on: index < root.lit
      readonly property bool leading: root.lit > 0 && index === root.lit - 1

      x: 4 + index * 7
      y: 4
      width: 4
      height: 8
      radius: 0
      color: on ? root.fillColor : "transparent"
      opacity: {
        if (!on) return 1
        if (root.charging) {
          // The cell nearest the chase position is brightest, the rest glow
          // at two dimmer steps so the sweep reads as motion, not a blink.
          var distance = Math.abs(index - root.chase)
          return distance < 0.5 ? 1 : (distance < 1.5 ? 0.55 : 0.3)
        }
        return leading ? root.breath : 1
      }

      Behavior on color { ColorAnimation { duration: 220 } }
    }
  }

  // The leading cell breathes, so the mark never looks frozen.
  SequentialAnimation on breath {
    running: true
    loops: Animation.Infinite
    NumberAnimation { from: 1; to: 0.55; duration: 900; easing.type: Easing.InOutQuad }
    NumberAnimation { from: 0.55; to: 1; duration: 900; easing.type: Easing.InOutQuad }
  }

  // While charging, a highlight runs across the lit cells.
  NumberAnimation on chase {
    running: root.charging
    loops: Animation.Infinite
    from: 0
    to: root.cells - 0.01
    duration: 1150
    easing.type: Easing.Linear
  }
}
