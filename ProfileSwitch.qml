pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui

// Three ways to spend the battery, as one sharp segmented switch. The active
// segment is filled with the selected surface, so the current mode reads at a
// glance and the other two stay quiet until hovered.
RowLayout {
  id: root

  property string current: ""
  property color foreground: Commons.Color.popups.text
  property color accent: Commons.Color.accent
  property string fontFamily: Style.font.family

  signal picked(string profile)

  spacing: Style.space(4)

  readonly property var options: [
    { key: "power-saver", label: "BATTERY SAVER" },
    { key: "balanced", label: "BALANCED" },
    { key: "performance", label: "PERFORMANCE" }
  ]

  Repeater {
    model: root.options

    Button {
      required property var modelData
      Layout.fillWidth: true
      Layout.preferredWidth: implicitWidth
      text: modelData.label
      fontSize: Style.font.caption
      fontFamily: root.fontFamily
      foreground: root.foreground
      accent: root.accent
      bordered: true
      active: root.current === String(modelData.key)
      horizontalPadding: Style.space(4)
      verticalPadding: Style.space(7)
      onClicked: root.picked(String(modelData.key))
    }
  }
}
