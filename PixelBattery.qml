import QtQuick

// A horizontal battery meter built out of pixel cells rather than a smooth
// progress bar. `unit` is one pixel block; every dimension is a whole number
// of blocks so the edges stay sharp at any scale. The cells share whatever
// width the caller gives it, so the same meter works narrow or full-width.
// The level drives the cell colour, the leading cell breathes, and charging
// sends a highlight chasing across the lit cells.
Item {
  id: root

  property real percent: 0
  property bool charging: false
  property bool critical: false
  property int cells: 8
  property real unit: 3
  property color foreground: "white"
  property color accent: "white"
  property color warning: "#e85d5d"

  readonly property int lit: Math.min(cells, Math.max(0, Math.ceil(Math.min(100, Math.max(0, percent)) / 100 * cells)))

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

  implicitWidth: cells * unit * 2 + (cells - 1) * gap + unit * 8
  implicitHeight: unit * 7
  readonly property real gap: Math.max(1, Math.round(unit * 0.5))

  Rectangle {
    id: shell
    anchors.left: parent.left
    anchors.verticalCenter: parent.verticalCenter
    width: parent.width - root.unit * 3
    height: parent.height
    color: "transparent"
    radius: 0
    border.width: Math.max(1, Math.round(root.unit * 0.75))
    border.color: root.strokeColor

    Behavior on border.color { ColorAnimation { duration: 220 } }
  }

  Rectangle {
    anchors.left: shell.right
    anchors.verticalCenter: parent.verticalCenter
    width: root.unit * 1.5
    height: Math.round(parent.height * 0.4)
    color: root.strokeColor

    Behavior on color { ColorAnimation { duration: 220 } }
  }

  Item {
    id: cellsArea
    x: shell.x + Math.round(root.unit * 1.25)
    width: shell.width - Math.round(root.unit * 2.5)
    height: Math.round(parent.height * 0.5)
    anchors.verticalCenter: parent.verticalCenter

    Repeater {
      model: root.cells

      Rectangle {
        required property int index
        readonly property real cellWidth: Math.max(1,
          (cellsArea.width - (root.cells - 1) * root.gap) / root.cells)
        x: index * (cellWidth + root.gap)
        width: cellWidth
        height: cellsArea.height
        radius: 0
        color: index < root.lit ? root.fillColor : "transparent"
        opacity: {
          if (index >= root.lit) return 1
          if (root.charging) {
            var distance = Math.abs(index - root.chase)
            return distance < 0.5 ? 1 : (distance < 1.5 ? 0.55 : 0.3)
          }
          return index === root.lit - 1 ? root.breath : 1
        }

        Behavior on color { ColorAnimation { duration: 220 } }
      }
    }
  }

  // The leading cell breathes, so the meter never looks frozen.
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
    duration: 1250
    easing.type: Easing.Linear
  }
}
