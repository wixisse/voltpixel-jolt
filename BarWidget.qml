pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

import "Pixels.js" as Pixels

// Volt Pixel: a battery and energy monitor in the bar, in the pixel language
// of joltpixel's TUI and sonus's icons. The bar shows a five-cell battery and the
// level; the panel below it is the whole readout, drawn out of pixel blocks.
Panel {
  id: root

  moduleName: "io.github.voltpixel.joltpixel"
  ipcTarget: "io.github.voltpixel.joltpixel"

  // ---- theme -------------------------------------------------------------

  readonly property color foreground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color danger: Commons.Color.urgent
  readonly property color popupText: Commons.Color.popups.text
  readonly property color popupDim: Util.alpha(Commons.Color.popups.text, 0.55)
  readonly property color track: Util.alpha(Commons.Color.popups.text, 0.14)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // ---- settings ----------------------------------------------------------

  readonly property bool showPercentage: setting("showPercentage", true) === true
  readonly property bool showGraph: setting("showGraph", true) === true
  readonly property int refreshSeconds: Math.max(2, Number(setting("refreshSeconds", 6)) || 6)

  // ---- state -------------------------------------------------------------

  property var snapshot: ({})
  property var history: []
  property bool busy: false
  property string engineError: ""
  property int capacity: 0
  property string batteryStatus: ""
  property string activeProfile: ""

  // ---- animated readouts ------------------------------------------------
  //
  // Every stat gets a display value with a Behavior, so a new sample eases in
  // instead of snapping. Text bindings read these values, which keeps the panel
  // feeling live without rebuilding any delegates.

  property real loadShown: 0
  property real memoryShown: 0
  property real tempShown: 0
  property real freqShown: 0
  property real drainShown: 0
  property real oneShown: 0
  property real fiveShown: 0
  property real fifteenShown: 0
  property real samplingPulse: 1
  property real livePulse: 1
  property real tickPulse: 1
  property int dataTick: 0
  property color statColor: root.popupText

  Behavior on loadShown { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
  Behavior on memoryShown { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
  Behavior on tempShown { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
  Behavior on freqShown { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
  Behavior on drainShown { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
  Behavior on oneShown { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
  Behavior on fiveShown { NumberAnimation { duration: 550; easing.type: Easing.OutCubic } }
  Behavior on fifteenShown { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }

  SequentialAnimation on samplingPulse {
    running: root.busy
    loops: Animation.Infinite
    NumberAnimation { from: 0.35; to: 1; duration: 600; easing.type: Easing.InOutQuad }
    NumberAnimation { from: 1; to: 0.35; duration: 600; easing.type: Easing.InOutQuad }
  }

  // The live dot keeps blinking between samples; the tick flash fires when a
  // new snapshot lands so the values visibly update instead of creeping.
  SequentialAnimation on livePulse {
    running: true
    loops: Animation.Infinite
    NumberAnimation { from: 1; to: 0.25; duration: 700; easing.type: Easing.InOutQuad }
    NumberAnimation { from: 0.25; to: 1; duration: 700; easing.type: Easing.InOutQuad }
  }

  NumberAnimation {
    id: tickFlash
    target: root
    property: "tickPulse"
    from: 0.35
    to: 1
    duration: 480
    easing.type: Easing.OutCubic
  }

  Timer {
    id: statFlash
    interval: 300
    repeat: false
    onTriggered: root.statColor = root.popupText
  }

  Behavior on statColor { ColorAnimation { duration: 280; easing.type: Easing.OutCubic } }

  onDataTickChanged: {
    tickFlash.restart()
    root.statColor = root.accent
    statFlash.restart()
  }

  readonly property int historyLength: 24

  readonly property var battery: snapshot.battery || ({})
  readonly property var cpu: snapshot.cpu || ({})
  readonly property var memory: snapshot.memory || ({})
  readonly property var processes: snapshot.processes || ([])
  readonly property var cores: cpu.per_core || ([])
  readonly property bool charging: batteryStatus === "Charging" || batteryStatus === "Full"
    || battery.charging === true
  readonly property int percent: capacity > 0 ? capacity : Math.round(Number(battery.percent) || 0)
  readonly property bool critical: percent <= 10 && !charging
  readonly property color levelColor: percent <= 15 ? danger : foreground
  // Battery gauges stay legible in every theme: green when healthy, amber as
  // it drops, orange near empty, the theme's urgent colour when critical.
  readonly property color levelTint: {
    if (root.percent <= 15) return root.danger
    if (root.percent <= 35) return "#e8a15a"
    if (root.percent <= 65) return "#d8b268"
    return "#8bc06a"
  }
  readonly property real cpuPercent: Number(cpu.percent) || 0
  readonly property real memoryPercent: Number(memory.percent) || 0
  readonly property string cpuTemperature: Number(cpu.temperature) > 0
    ? Math.round(Number(cpu.temperature)) + "C" : "-"
  readonly property string cpuFrequency: Number(cpu.freq_mhz) > 0
    ? (Number(cpu.freq_mhz) / 1000).toFixed(1) + "GHZ" : "-"
  readonly property string batteryDetail: {
    var parts = []
    if (Number(battery.volts) > 0) parts.push(Number(battery.volts).toFixed(2) + "V")
    if (battery.cycles) parts.push(battery.cycles + " CYCLES")
    if (battery.health) parts.push(Pixels.health(battery.health) + " HEALTH")
    if (Number(battery.temperature) > 0) parts.push(Math.round(battery.temperature) + "C")
    return parts.join("  -  ")
  }
  readonly property string drainText: Number(battery.drain_per_hour) > 0
    ? Number(battery.drain_per_hour).toFixed(1) + "%/H" : "-"
  readonly property string loadText: root.oneShown.toFixed(1) + "  " + root.fiveShown.toFixed(1)
    + "  " + root.fifteenShown.toFixed(1)
  readonly property real graphCeiling: {
    var peak = 0
    for (var i = 0; i < history.length; i++) peak = Math.max(peak, Number(history[i]) || 0)
    return Math.min(100, Math.max(20, peak))
  }
  readonly property string enginePath: decodeURIComponent(
    String(Qt.resolvedUrl("bin/jolt-engine")).replace(/^file:\/\//, ""))

  readonly property string profileLabel: {
    if (activeProfile === "power-saver") return "SAVER"
    if (activeProfile === "balanced") return "BALANCED"
    if (activeProfile === "performance") return "PERFORMANCE"
    return "-"
  }

  function readProfile() {
    if (profileReader.running) return
    profileReader.running = true
  }

  function setProfile(name) {
    if (name === "" || name === activeProfile) return
    activeProfile = name
    profileWriter.command = ["omarchy-powerprofiles-set", "autodetect", name]
    profileWriter.running = true
  }

  function ingestProfiles(text) {
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var parts = lines[i].trim().split("\t")
      if (parts.length >= 2 && parts[1] === "1" && parts[0] !== "") {
        activeProfile = parts[0]
        return
      }
    }
  }

  function refresh() {
    if (engine.running) return
    busy = true
    engine.running = true
  }

  function ingest(text) {
    var parsed = null
    try {
      parsed = JSON.parse(String(text || ""))
    } catch (error) {
      engineError = "ENGINE"
      return
    }
    if (!parsed || parsed.error) {
      engineError = "ENGINE"
      return
    }
    engineError = ""
    snapshot = parsed
    var sample = Math.min(100, Math.max(0, Number(parsed.cpu && parsed.cpu.percent) || 0))
    root.loadShown = sample
    root.memoryShown = Number(parsed.memory && parsed.memory.used) || 0
    root.tempShown = Number(parsed.cpu && parsed.cpu.temperature) || 0
    root.freqShown = Number(parsed.cpu && parsed.cpu.freq_mhz) || 0
    root.drainShown = Number(parsed.battery && parsed.battery.drain_per_hour) || 0
    root.oneShown = Number(parsed.cpu && parsed.cpu.one) || 0
    root.fiveShown = Number(parsed.cpu && parsed.cpu.five) || 0
    root.fifteenShown = Number(parsed.cpu && parsed.cpu.fifteen) || 0
    var next = history.slice()
    if (next.length === 0) {
      // Start the graph at the current reading rather than with an empty strip
      // that reads as a broken widget.
      while (next.length < historyLength) next.push(sample)
    } else {
      next.push(sample)
      while (next.length > historyLength) next.shift()
    }
    history = next

    // Cue that fresh numbers arrived: the stats flash to the accent colour and
    // fade back while the whole row eases up from a dim state.
    root.dataTick += 1
  }

  onOpenedChanged: if (opened) {
    refresh()
    readProfile()
  }

  Component.onCompleted: {
    refresh()
    readProfile()
  }

  // ---- bar ---------------------------------------------------------------

  // The mark is drawn rather than scaled: a WidgetButton underneath carries
  // the click, the tooltip and the press feel, and the pixel art and the label
  // sit on top at their natural size so the one-pixel lines stay one pixel.
  implicitWidth: barContent.implicitWidth + Style.space(12)
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button

    anchors.fill: parent
    bar: root.bar
    text: ""
    keepSpace: true
    fixedWidth: root.implicitWidth
    tooltipText: {
      if (root.engineError !== "") return "Volt Pixel - engine error"
      var parts = [root.percent + "%"]
      if (root.charging) parts.push(root.battery.status === "full" ? "full" : "charging")
      if (root.battery.hours_left) parts.push(Pixels.duration(root.battery.hours_left) + " left")
      if (root.battery.drain_per_hour) parts.push(Pixels.watts(root.battery.watts) + " - "
        + Number(root.battery.drain_per_hour).toFixed(1) + "%/h")
      else parts.push(Pixels.watts(root.battery.watts))
      if (root.battery.temperature) parts.push(Math.round(root.battery.temperature) + "C")
      if (root.battery.cycles) parts.push(root.battery.cycles + " cycles")
      parts.push("cpu " + Math.round(root.cpuPercent) + "%")
      return "Volt Pixel - " + parts.join(" - ")
    }

    onPressed: function (mouseButton) {
      if (mouseButton === Qt.RightButton) root.refresh()
      else root.toggle()
    }
  }

  Grid {
    id: barContent

    anchors.centerIn: button
    columns: root.vertical ? 1 : 2
    spacing: Style.space(5)

    Text {
      visible: root.showPercentage
      width: visible ? implicitWidth : 0
      height: 16
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.PlainText
      text: root.percent + "%"
      color: root.levelTint
      font.family: root.fontFamily
      font.pixelSize: Style.bar.iconFont
      renderType: Text.NativeRendering

      Behavior on color { ColorAnimation { duration: 260 } }
    }

    Item {
      width: 36
      height: 16

      BarBattery {
        anchors.centerIn: parent
        percent: root.percent
        charging: root.charging
        critical: root.critical
        foreground: root.levelColor
        accent: root.accent
        warning: root.danger
      }
    }
  }

  // ---- popup -------------------------------------------------------------

  PopupCard {
    id: popup

    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    contentWidth: popup.fittedContentWidth(Style.space(360))
    contentHeight: popup.fittedContentHeight(body.implicitHeight, Style.space(820))

    ColumnLayout {
      id: body

      anchors.fill: parent
      spacing: Style.space(10)

      // ---- battery hero ----
      BorderSurface {
        Layout.fillWidth: true
        Layout.preferredHeight: hero.implicitHeight + Style.space(24)
        radius: 0
        color: Style.normalFillFor(root.popupText, root.accent)
        borderSpec: Border.controlSpec("normal", root.popupText, root.accent)

        RowLayout {
          id: hero

          anchors.fill: parent
          anchors.margins: Style.space(12)
          spacing: Style.space(14)

          PixelText {
            text: root.percent + "%"
            pixelSize: 5
            color: root.levelTint
            Layout.alignment: Qt.AlignVCenter
          }

          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)

            PixelBattery {
              Layout.fillWidth: true
              Layout.preferredHeight: 21
              percent: root.percent
              charging: root.charging
              critical: root.critical
              cells: 8
              unit: 3
              foreground: root.popupText
              accent: root.accent
              warning: root.danger
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              Rectangle {
                Layout.preferredWidth: 6
                Layout.preferredHeight: 6
                Layout.alignment: Qt.AlignVCenter
                radius: 0
                color: root.accent
                opacity: root.livePulse
              }

              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: (root.charging ? "POWER IN " : "DRAW ") + Pixels.watts(root.battery.watts)
                color: root.popupDim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 0.6
              }

              Text {
                textFormat: Text.PlainText
                text: {
                  if (root.charging && root.battery.hours_to_full)
                    return "FULL IN " + Pixels.duration(root.battery.hours_to_full)
                  if (!root.charging && root.battery.hours_left)
                    return Pixels.duration(root.battery.hours_left) + " LEFT"
                  return root.charging ? "ON AC" : "NO ESTIMATE"
                }
                color: root.popupText
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 0.6
              }
            }
          }
        }
      }

      // ---- battery detail ----
      Text {
        Layout.fillWidth: true
        visible: root.batteryDetail !== ""
        textFormat: Text.PlainText
        text: root.batteryDetail
        color: root.popupDim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
        font.letterSpacing: 0.6
        horizontalAlignment: Text.AlignRight
      }

      // ---- stats ----
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(14)
        opacity: root.tickPulse

        Repeater {
          model: [
            { label: "LOAD" },
            { label: "MEMORY" },
            { label: "CPU TEMP" },
            { label: "DRAIN" }
          ]

          ColumnLayout {
            required property var modelData
            required property int index
            Layout.fillWidth: true
            spacing: 1

            Text {
              textFormat: Text.PlainText
              text: modelData.label
              color: root.popupDim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 0.8
            }
            Text {
              textFormat: Text.PlainText
              text: {
                if (index === 0) return Math.round(root.loadShown) + "%"
                if (index === 1) return root.memoryShown > 0
                  ? root.memoryShown.toFixed(1) + "/" + root.memory.total + "G" : "-"
                if (index === 2) return root.tempShown > 0
                  ? Math.round(root.tempShown) + "C" : "-"
                return root.drainShown > 0 ? root.drainShown.toFixed(1) + "%/H" : "-"
              }
              color: root.statColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }
          }
        }
      }

      // ---- power profile ----
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(6)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          PanelSectionHeader {
            Layout.fillWidth: true
            text: "POWER PROFILE"
            foreground: root.popupText
            fontFamily: root.fontFamily
          }

          Text {
            textFormat: Text.PlainText
            text: root.profileLabel
            color: root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            font.letterSpacing: 0.6
          }
        }

        ProfileSwitch {
          Layout.fillWidth: true
          current: root.activeProfile
          foreground: root.popupText
          accent: root.accent
          fontFamily: root.fontFamily
          onPicked: function (profile) { root.setProfile(profile) }
        }
      }

      // ---- cpu ----
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        PanelSectionHeader {
          Layout.fillWidth: true
          text: "CPU"
          foreground: root.popupText
          fontFamily: root.fontFamily
        }

        Text {
          textFormat: Text.PlainText
          text: (root.freqShown > 0 ? (root.freqShown / 1000).toFixed(1) + "GHZ" : "-")
            + "  -  " + (root.tempShown > 0 ? Math.round(root.tempShown) + "C" : "-")
          color: root.popupDim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
          elide: Text.ElideRight
          Layout.maximumWidth: popup.contentWidth * 0.6
        }
      }

      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(10)

        CoreBars {
          Layout.fillWidth: true
          Layout.preferredHeight: 26
          values: root.cores
          steps: 8
          gap: 3
          color: root.accent
          trackColor: root.track
        }

        ColumnLayout {
          spacing: 1
          Layout.alignment: Qt.AlignVCenter

          Text {
            textFormat: Text.PlainText
            text: root.loadText
            color: root.popupText
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            font.bold: true
            horizontalAlignment: Text.AlignRight
            Layout.alignment: Qt.AlignRight
          }
          Text {
            textFormat: Text.PlainText
            text: "LOAD 1 5 15"
            color: root.popupDim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            font.letterSpacing: 0.6
            horizontalAlignment: Text.AlignRight
            Layout.alignment: Qt.AlignRight
          }
        }
      }

      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 1
        color: root.track
      }

      // ---- processes ----
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        PanelSectionHeader {
          Layout.fillWidth: true
          text: "ENERGY IMPACT"
          foreground: root.popupText
          fontFamily: root.fontFamily
        }

        Text {
          textFormat: Text.PlainText
          text: root.processes.length > 0 ? root.processes.length + " PROC" : ""
          color: root.popupDim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }

      Text {
        visible: root.processes.length === 0
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: root.busy ? "SAMPLING..." : "NO PROCESSES ABOVE THE FLOOR"
        opacity: root.busy ? root.samplingPulse : 1
        color: root.popupDim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: true
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(4)
        visible: root.processes.length > 0

        Repeater {
          model: root.processes

          RowLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: Style.space(6)
            opacity: 0
            Component.onCompleted: opacity = 1

            Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }

            Rectangle {
              Layout.preferredWidth: 5
              Layout.preferredHeight: 5
              Layout.alignment: Qt.AlignVCenter
              radius: 0
              color: modelData.share >= 0.6 ? root.accent : root.popupDim
            }

            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: Pixels.shorten(modelData.name, 18)
              elide: Text.ElideRight
              color: root.popupText
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }

            Item {
              Layout.preferredWidth: 48
              Layout.preferredHeight: 7
              Layout.alignment: Qt.AlignVCenter

              Rectangle {
                anchors.fill: parent
                radius: 0
                color: root.track
              }
              Rectangle {
                width: Math.round(parent.width * Math.min(1, Math.max(0, Number(modelData.share) || 0)))
                height: parent.height
                radius: 0
                color: root.accent

                Behavior on width { NumberAnimation { duration: 480; easing.type: Easing.OutCubic } }
              }
            }

            Text {
              Layout.preferredWidth: 42
              horizontalAlignment: Text.AlignRight
              textFormat: Text.PlainText
              text: Math.round(Number(modelData.cpu) || 0) + "%"
              color: root.popupDim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }
      }

      // ---- graph ----
      Item {
        Layout.fillWidth: true
        Layout.preferredHeight: graphColumn.implicitHeight
        visible: root.showGraph

        ColumnLayout {
          id: graphColumn
          anchors.fill: parent
          spacing: Style.space(4)

          PanelSectionHeader {
            Layout.fillWidth: true
            text: "LOAD HISTORY"
            foreground: root.popupText
            fontFamily: root.fontFamily
          }

          PixelGraph {
            Layout.fillWidth: true
            Layout.preferredHeight: 26
            bars: root.historyLength
            steps: 8
            gap: 1
            ceiling: root.graphCeiling
            values: root.history
            color: root.accent
            emptyColor: root.track
          }
        }
      }

      Text {
        visible: root.engineError !== ""
        Layout.fillWidth: true
        textFormat: Text.PlainText
        text: "ENGINE FAILED - RIGHT-CLICK TO RETRY"
        color: root.danger
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        font.letterSpacing: 0.6
      }
    }
  }

  // ---- data --------------------------------------------------------------

  // The level and the charger state come straight out of sysfs, so the bar
  // follows a cable being plugged in without spawning anything.
  FileView {
    id: capacityFile

    path: "/sys/class/power_supply/BAT0/capacity"
    blockLoading: false
    printErrors: false
    watchChanges: true
    onLoaded: root.capacity = Math.round(Number(text()) || 0)
    onFileChanged: reload()
  }

  FileView {
    id: statusFile

    path: "/sys/class/power_supply/BAT0/status"
    blockLoading: false
    printErrors: false
    watchChanges: true
    onLoaded: root.batteryStatus = String(text()).trim()
    onFileChanged: reload()
  }

  // sysfs attributes do not reliably raise inotify events, so the level is
  // also re-read on a slow timer to keep the bar honest on machines where the
  // watch never fires.
  Timer {
    interval: 30000
    running: true
    repeat: true
    onTriggered: {
      capacityFile.reload()
      statusFile.reload()
    }
  }

  Process {
    id: engine

    command: [root.enginePath]

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.ingest(text)
    }

    onExited: function (code) {
      root.busy = false
      if (code !== 0 && root.engineError === "") root.engineError = "ENGINE"
    }
  }

  Process {
    id: profileReader

    command: ["omarchy-powerprofiles-list", "--active-state"]

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.ingestProfiles(text)
    }
  }

  Process {
    id: profileWriter

    command: ["omarchy-powerprofiles-set", "autodetect", "balanced"]

    onExited: root.readProfile()
  }

  // Sampling only while the panel is on screen: a snapshot reads every process
  // in /proc twice, and nobody needs that history while the panel is closed.
  Timer {
    interval: root.refreshSeconds * 1000
    running: root.opened
    repeat: true
    onTriggered: root.refresh()
  }
}
