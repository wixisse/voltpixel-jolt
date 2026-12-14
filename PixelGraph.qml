import QtQuick

// A pixel bar graph of the last samples, newest on the right. Heights are
// quantized to `steps` blocks so the line reads as pixel art, not as a smooth
// chart.
Item {
  id: root

  property var values: []
  property int bars: 40
  property int steps: 8
  // The value at which a bar is full. The panel passes the peak of the window,
  // floored, so activity is visible instead of a strip of one-block dashes.
  property real ceiling: 100
  property real gap: 1
  property color color: "white"
  property color emptyColor: "white"

  // A baseline under the bars: empty samples then read as "no reading yet"
  // instead of as a row of dashes.
  Rectangle {
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    height: 1
    color: root.emptyColor
  }

  Row {
    id: row
    anchors.fill: parent
    spacing: root.gap

    Repeater {
      model: root.bars

      Item {
        required property int index
        width: Math.max(1, (row.width - (root.bars - 1) * root.gap) / root.bars)
        height: row.height

        readonly property real sample: {
          var list = root.values
          var offset = root.bars - list.length
          var position = index - offset
          return position >= 0 && position < list.length ? Number(list[position]) || 0 : 0
        }

        readonly property int blocks: Math.min(root.steps,
          Math.max(0, Math.round(sample / Math.max(1, root.ceiling) * root.steps)))

        Rectangle {
          anchors.bottom: parent.bottom
          width: parent.width
          height: blocks > 0
            ? Math.max(1, Math.round(parent.height * blocks / root.steps))
            : 0
          radius: 0
          color: blocks > 0 ? root.color : root.emptyColor

          Behavior on height { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
          Behavior on color { ColorAnimation { duration: 260 } }
        }
      }
    }
  }
}
