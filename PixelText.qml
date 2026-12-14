import QtQuick
import "Pixels.js" as Pixels

// A line of text drawn as 3x5 pixel blocks. The pixel size is the size of one
// block, so the same string reads at label size or at display size.
Item {
  id: root

  property string text: ""
  property color color: "white"
  property real pixelSize: 3

  readonly property var grid: Pixels.grid(root.text)

  implicitWidth: grid.width * pixelSize
  implicitHeight: grid.height * pixelSize

  Repeater {
    model: root.grid.cells

    Rectangle {
      required property var modelData
      x: modelData[0] * root.pixelSize
      y: modelData[1] * root.pixelSize
      width: root.pixelSize
      height: root.pixelSize
      color: root.color
    }
  }
}
