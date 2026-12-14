import QtQuick

// A horizontal battery meter built out of pixel cells rather than a smooth
// progress bar. `unit` is one pixel block; every dimension is a whole number
// of blocks so the edges stay sharp at any scale. The cells share whatever
// width the caller gives it, so the same meter works narrow or full-width.
Item {
  id: root

  property real percent: 0
  property bool charging: false
  property int cells: 8
  property real unit: 3
  property color foreground: "white"
  property color accent: "white"
  property color warning: "white"

  readonly property int lit: Math.min(cells, Math.max(0, Math.ceil(Math.min(100, Math.max(0, percent)) / 100 * cells)))
  readonly property color fillColor: percent <= 15 ? warning : (charging ? accent : foreground)
  property real pulse: 1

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
    border.color: root.foreground
  }

  Rectangle {
    anchors.left: shell.right
    anchors.verticalCenter: parent.verticalCenter
    width: root.unit * 1.5
    height: Math.round(parent.height * 0.4)
    color: root.foreground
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
        opacity: root.charging && index === root.lit - 1 ? root.pulse : 1
      }
    }
  }

  SequentialAnimation on pulse {
    running: root.charging
    loops: Animation.Infinite
    alwaysRunToEnd: true
    NumberAnimation { from: 1; to: 0.4; duration: 700; easing.type: Easing.InOutQuad }
    NumberAnimation { from: 0.4; to: 1; duration: 700; easing.type: Easing.InOutQuad }
  }
}
