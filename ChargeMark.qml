import QtQuick

// A small pixel charge mark shown beside the bar percentage: a bolt while the
// battery is charging, a cord once it is full. Drawn with whole-pixel
// rectangles so it stays sharp at the bar's natural size and follows the
// theme colours the caller passes in.
Item {
  id: root

  property bool charging: false
  property bool full: false
  property color boltColor: "#e8a15a"
  property color cordColor: "#8bc06a"

  readonly property bool showBolt: charging && !full
  readonly property bool showCord: full

  implicitWidth: showCord ? 10 : (showBolt ? 7 : 0)
  implicitHeight: 16

  // Lightning bolt on a 7x12 pixel grid.
  Item {
    visible: root.showBolt
    width: 7
    height: 12
    anchors.verticalCenter: parent.verticalCenter

    Repeater {
      model: [
        { x: 3, y: 0, w: 4, h: 2 },
        { x: 2, y: 2, w: 4, h: 2 },
        { x: 1, y: 4, w: 4, h: 2 },
        { x: 0, y: 6, w: 7, h: 2 },
        { x: 3, y: 8, w: 4, h: 2 },
        { x: 2, y: 10, w: 3, h: 2 }
      ]

      Rectangle {
        required property var modelData
        x: modelData.x
        y: modelData.y
        width: modelData.w
        height: modelData.h
        radius: 0
        color: root.boltColor
      }
    }
  }

  // Plug with its cable, for the full state: two prongs, the body, and the
  // cord leaving the bottom.
  Item {
    visible: root.showCord
    width: 10
    height: 14
    anchors.verticalCenter: parent.verticalCenter

    Repeater {
      model: [
        { x: 1, y: 0, w: 2, h: 3 },
        { x: 4, y: 0, w: 2, h: 3 },
        { x: 0, y: 3, w: 6, h: 6 },
        { x: 2, y: 9, w: 2, h: 3 },
        { x: 2, y: 12, w: 8, h: 2 }
      ]

      Rectangle {
        required property var modelData
        x: modelData.x
        y: modelData.y
        width: modelData.w
        height: modelData.h
        radius: 0
        color: root.cordColor
      }
    }
  }
}
