import QtQuick

// One thin pixel meter per core. The bars share whatever width the caller
// gives them, so the row works as a compact block or as a full-width
// equalizer. A track stays visible under each bar so an idle core still reads
// as a core rather than as a gap.
Item {
  id: root

  property var values: []
  property int steps: 8
  property real gap: 3
  property real minimumBarWidth: 4
  property color color: "white"
  property color trackColor: "white"

  implicitWidth: Math.max(0, values.length * minimumBarWidth
    + Math.max(0, values.length - 1) * gap)
  implicitHeight: 24

  Row {
    id: row
    anchors.fill: parent
    spacing: root.gap

    Repeater {
      model: root.values

      Item {
        required property var modelData
        readonly property real barWidth: Math.max(root.minimumBarWidth,
          (row.width - Math.max(0, root.values.length - 1) * root.gap) / Math.max(1, root.values.length))
        width: barWidth
        height: row.height

        readonly property int blocks: Math.min(root.steps,
          Math.max(0, Math.round(Math.min(100, Math.max(0, Number(modelData) || 0)) / 100 * root.steps)))

        Rectangle {
          anchors.fill: parent
          radius: 0
          color: root.trackColor
        }

        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: parent.blocks > 0
            ? Math.max(2, Math.round(parent.height * parent.blocks / root.steps))
            : 0
          radius: 0
          color: root.color

          Behavior on height { NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }
          Behavior on color { ColorAnimation { duration: 260 } }
        }
      }
    }
  }
}
