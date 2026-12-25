import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "History.js" as History

// Bar widget that opens a read-only, scrollable view of the notification
// daemon's persisted history (~/.local/state/omarchy/notifications/history.json).
// The daemon owns that file; this widget only reads it, formats it as plain
// text and never re-runs anything a notification carried.
BarWidget {
  id: root
  moduleName: "loren.notification-history"

  property bool opened: false
  property bool popoutSwitchClosing: false

  readonly property color foreground: bar ? bar.foreground : Commons.Color.popups.text
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent

  function open() {
    opened = true
  }

  function close() {
    opened = false
  }

  function toggle() {
    opened = !opened
  }

  function closeForPopoutSwitch() {
    popoutSwitchClosing = true
    close()
    Qt.callLater(function() { root.popoutSwitchClosing = false })
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰂚"
    slotSize: Style.bar.statusSlot
    tooltipText: strings.t("tooltip")

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(720))
    contentHeight: panel.fittedContentHeight(Style.space(560), Style.space(620))

    content: Item {
      id: content

      implicitHeight: Style.space(560)
      focus: true
      Keys.priority: Keys.BeforeItem

      property string filterText: ""
      property int selectedIndex: 0
      property bool cursorActive: false
      property string rawHistory: "[]"
      property var entries: []
      property var dayLabels: ({})
      property bool copied: false

      readonly property string historyPath: Quickshell.env("HOME") + "/.local/state/omarchy/notifications/history.json"
      readonly property int cornerRadius: Style.cornerRadius
      readonly property string fontFamily: Style.font.family
      readonly property int contentSpacing: Style.spacing.md
      readonly property int headerHeight: Math.max(Style.space(34), Style.font.heading + Style.spacing.controlPaddingY * 2)
      readonly property int searchHeight: Math.max(Style.space(36), Style.font.title + Style.spacing.inputPaddingY * 2)
      readonly property int footerHeight: Math.max(Style.space(18), Style.font.caption + Style.space(6))
      readonly property int listInset: Style.space(14)

      function resetForOpen() {
        content.filterText = ""
        content.selectedIndex = 0
        content.cursorActive = true
        content.copied = false
        copyTimer.stop()
        pointerGate.reset()
        content.rebuildDisplay(false)
        historyFile.reload()
        Qt.callLater(function() {
          if (root.opened) content.forceActiveFocus()
        })
      }

      function setHistory(text) {
        content.rawHistory = String(text || "[]")
        if (root.opened) content.rebuildDisplay(true)
      }

      function rebuildDisplay(preserveSelection) {
        var previousKey = ""
        if (preserveSelection && content.selectedIndex >= 0 && content.selectedIndex < displayModel.count)
          previousKey = String(displayModel.get(content.selectedIndex).entryKey || "")

        var loaded = History.parseHistory(content.rawHistory, Date.now() / 1000)
        content.entries = loaded
        var filtered = History.filterEntries(loaded, content.filterText)

        var locale = Qt.locale(Commons.I18n.formatLocale)
        var today = new Date()
        var yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1, 12)
        var todayKey = History.dayKey(today)
        var yesterdayKey = History.dayKey(yesterday)
        var labels = ({})
        for (var d = 0; d < filtered.length; d++) {
          var dayKey = filtered[d].day
          if (Object.prototype.hasOwnProperty.call(labels, dayKey)) continue
          if (dayKey === todayKey) labels[dayKey] = strings.t("day.today")
          else if (dayKey === yesterdayKey) labels[dayKey] = strings.t("day.yesterday")
          else labels[dayKey] = locale.toString(new Date(filtered[d].ts * 1000), "ddd d MMM")
        }
        content.dayLabels = labels

        displayModel.clear()
        var nextSelected = 0
        for (var i = 0; i < filtered.length; i++) {
          var entry = filtered[i]
          var summary = entry.summary
          var body = entry.body
          if (!summary && !body) summary = strings.t("unknownApp")
          displayModel.append({
            entryKey: entry.key,
            app: entry.app || strings.t("unknownApp"),
            appIcon: entry.appIcon,
            glyph: entry.glyph,
            summary: summary,
            body: body,
            fullText: History.fullText(entry),
            urgency: entry.urgency,
            ts: entry.ts,
            timeLabel: locale.toString(new Date(entry.ts * 1000), "HH:mm"),
            day: entry.day
          })
          if (previousKey && entry.key === previousKey) nextSelected = i
        }

        if (displayModel.count === 0) {
          content.selectedIndex = 0
        } else if (preserveSelection && previousKey) {
          content.selectedIndex = nextSelected
        } else if (!preserveSelection) {
          content.selectedIndex = 0
        } else if (content.selectedIndex >= displayModel.count) {
          content.selectedIndex = displayModel.count - 1
        } else if (content.selectedIndex < 0) {
          content.selectedIndex = 0
        }

        Qt.callLater(function() {
          if (displayModel.count === 0) return
          if (preserveSelection && previousKey) historyList.positionViewAtIndex(content.selectedIndex, ListView.Contain)
          else historyList.positionViewAtBeginning()
        })
      }

      function dayLabel(dayKey) {
        return content.dayLabels[dayKey] || ""
      }

      function setFilter(nextFilter) {
        content.filterText = nextFilter
        content.selectedIndex = 0
        content.cursorActive = true
        pointerGate.reset()
        content.rebuildDisplay(false)
      }

      function select(delta) {
        var count = displayModel.count
        if (count === 0) return
        pointerGate.reset()
        if (!content.cursorActive) {
          content.cursorActive = true
          content.selectedIndex = delta < 0 ? count - 1 : 0
        } else {
          content.selectedIndex = (content.selectedIndex + delta + count) % count
        }
        historyList.positionViewAtIndex(content.selectedIndex, ListView.Contain)
      }

      function selectAbsolute(index) {
        var count = displayModel.count
        if (count === 0) return
        pointerGate.reset()
        content.cursorActive = true
        content.selectedIndex = Math.max(0, Math.min(index, count - 1))
        historyList.positionViewAtIndex(content.selectedIndex, ListView.Contain)
      }

      function selectPage(delta) {
        var count = displayModel.count
        if (count === 0) return
        var rowStep = Style.space(74)
        var visibleRows = Math.max(1, Math.floor(historyList.height / Math.max(1, rowStep)))
        content.select(delta * visibleRows)
      }

      function selectFromPointer(index, item, mouse) {
        if (!pointerGate.moved(item, mouse)) return
        content.cursorActive = true
        content.selectedIndex = index
      }

      function slug(value) {
        return String(value || "").slice(0, 100).toLowerCase()
          .replace(/[^a-z0-9._-]+/g, "-").replace(/^[-.]+|[-.]+$/g, "").slice(0, 100)
      }

      function iconName(value) {
        var name = String(value || "")
        return /^[A-Za-z0-9_][A-Za-z0-9_.-]{0,255}$/.test(name) ? name : ""
      }

      function uniqueNames(values) {
        var out = []
        for (var i = 0; i < values.length; i++) {
          var value = String(values[i] || "")
          if (value && out.indexOf(value) === -1) out.push(value)
        }
        return out
      }

      function iconSourceFor(value, library) {
        var icon = String(value || "")
        if (!icon) return ""
        if (icon.indexOf("file://") === 0 || icon.indexOf("image://") === 0) return icon
        if (icon.charAt(0) === "/") return Util.fileUrl(icon)
        if (library && library.iconIndex
            && Object.prototype.hasOwnProperty.call(library.iconIndex, icon))
          return library.iconSource(icon)
        return Quickshell.iconPath(icon, true) || ""
      }

      function desktopEntryFor(key) {
        var wanted = String(key || "").trim().toLowerCase()
        if (!wanted) return null
        var found = DesktopEntries.heuristicLookup(key)
        if (found) return found
        var bare = wanted.slice(-8) === ".desktop" ? wanted.slice(0, -8) : wanted
        var values = DesktopEntries.applications.values
        for (var i = 0; i < values.length; i++) {
          var entry = values[i]
          if (!entry || entry.noDisplay) continue
          if (String(entry.id || "").toLowerCase() === bare
              || String(entry.name || "").trim().toLowerCase() === wanted
              || String(entry.startupClass || "").toLowerCase() === bare)
            return entry
        }
        return null
      }

      // Resolve the app through its desktop entry first, the way the launcher
      // and dock do, so the row shows the installed app's real icon rather
      // than whatever short name the notification daemon happened to pass.
      function resolveIcon(icon, app) {
        // Track the desktop-entry list so an app installed after the shell
        // started gets its icon without a restart.
        var appsRevision = DesktopEntries.applications.values.length
        var rawIcon = iconName(icon)
        var appName = String(app || "").trim()
        var appSlug = slug(appName)
        var library = bar ? bar.shell ? bar.shell.appLibrary : null : null

        var entryKeys = uniqueNames([rawIcon, appName, appSlug])
        for (var i = 0; i < entryKeys.length; i++) {
          var entry = desktopEntryFor(entryKeys[i])
          if (!entry) continue
          var entrySource = iconSourceFor(entry.icon, library)
          if (entrySource) return entrySource
        }

        var names = uniqueNames([rawIcon, iconName(appSlug), iconName(appName)])
        for (var j = 0; j < names.length; j++) {
          var source = iconSourceFor(names[j], library)
          if (source) return source
        }
        return ""
      }

      function copyText(text) {
        if (!text) return
        if (copyProc.running) {
          copyProc.queued = text
          return
        }
        copyProc.payload = text
        copyProc.queued = ""
        copyProc.stdinEnabled = true
        copyProc.command = ["wl-copy"]
        copyProc.running = true
        content.copied = true
        copyTimer.restart()
      }

      function copyIndex(index) {
        if (index < 0 || index >= displayModel.count) return
        var row = displayModel.get(index)
        content.copyText(String(row.fullText || ""))
      }

      Component.onCompleted: {
        pointerGate.reset()
        if (root.opened) content.resetForOpen()
      }

      Connections {
        target: root
        function onOpenedChanged() {
          if (root.opened) {
            content.resetForOpen()
          } else {
            content.copied = false
            copyTimer.stop()
          }
        }
      }

      Connections {
        target: Commons.I18n
        function onStringsChanged() {
          if (root.opened) content.rebuildDisplay(true)
        }
      }

      ListModel { id: displayModel }

      PointerMoveGate {
        id: pointerGate
        referenceItem: content
      }

      Timer {
        id: copyTimer
        interval: 1400
        repeat: false
        onTriggered: content.copied = false
      }

      Process {
        id: copyProc
        property string payload: ""
        property string queued: ""
        stdinEnabled: true
        onStarted: {
          var data = copyProc.payload
          copyProc.payload = ""
          if (copyProc.stdinEnabled) {
            copyProc.write(data)
            copyProc.stdinEnabled = false
          }
        }
        onExited: function(exitCode) {
          if (copyProc.queued) {
            var next = copyProc.queued
            copyProc.queued = ""
            content.copyText(next)
            return
          }
          if (exitCode !== 0) {
            content.copied = false
            copyTimer.stop()
          }
        }
      }

      // The daemon rewrites history.json; follow it without ever writing back.
      FileView {
        id: historyFile
        path: content.historyPath
        watchChanges: true
        printErrors: false
        onLoaded: content.setHistory(text())
        onLoadFailed: content.setHistory("[]")
        onFileChanged: reload()
      }

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) {
          if (content.filterText) content.setFilter("")
          else root.close()
          event.accepted = true
        } else if (Util.editsFilter(event, content.filterText)) {
          content.setFilter(Util.editedFilter(event, content.filterText))
          event.accepted = true
        } else if (event.key === Qt.Key_Up) {
          content.select(-1)
          event.accepted = true
        } else if (event.key === Qt.Key_Down) {
          content.select(1)
          event.accepted = true
        } else if (event.key === Qt.Key_PageUp) {
          content.selectPage(-1)
          event.accepted = true
        } else if (event.key === Qt.Key_PageDown) {
          content.selectPage(1)
          event.accepted = true
        } else if (event.key === Qt.Key_Home) {
          content.selectAbsolute(0)
          event.accepted = true
        } else if (event.key === Qt.Key_End) {
          content.selectAbsolute(displayModel.count - 1)
          event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          if (content.cursorActive) content.copyIndex(content.selectedIndex)
          else if (displayModel.count > 0) content.cursorActive = true
          event.accepted = true
        } else if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier)) {
          content.copyIndex(content.selectedIndex)
          event.accepted = true
        } else if (event.text && event.text.length === 1
                   && event.text.charCodeAt(0) >= 32
                   && event.text.charCodeAt(0) !== 127
                   && (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) === 0) {
          content.setFilter(content.filterText + event.text)
          event.accepted = true
        }
      }

      Column {
        anchors.fill: parent
        spacing: content.contentSpacing

        Item {
          width: parent.width
          height: content.headerHeight

          Text {
            id: titleText
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: scopeText.left
            anchors.rightMargin: Style.spacing.sm
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("title")
            color: root.foreground
            font.family: content.fontFamily
            font.pixelSize: Style.font.heading
            font.weight: Font.DemiBold
            elide: Text.ElideRight
          }

          Text {
            id: scopeText
            textFormat: Text.PlainText
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("scope")
            color: root.foreground
            opacity: 0.55
            font.family: content.fontFamily
            font.pixelSize: Style.font.bodySmall
          }
        }

        BorderSurface {
          id: searchField
          width: parent.width
          height: content.searchHeight
          radius: content.cornerRadius
          color: Style.normalFillFor(root.foreground, root.accent, root.urgent)
          borderSpec: Border.controlSpec(content.filterText.length > 0 ? "focus" : "normal",
            root.foreground, root.accent, root.urgent)

          MouseArea {
            anchors.fill: parent
            onClicked: content.forceActiveFocus()
          }

          Text {
            id: searchIcon
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.leftMargin: Style.spacing.controlPaddingX
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍉"
            color: content.filterText.length > 0 ? root.accent : Util.alpha(root.foreground, 0.5)
            font.family: content.fontFamily
            font.pixelSize: Style.font.title
          }

          Text {
            textFormat: Text.PlainText
            anchors.left: searchIcon.right
            anchors.leftMargin: Style.spacing.controlGap
            anchors.right: parent.right
            anchors.rightMargin: Style.spacing.controlPaddingX
            anchors.verticalCenter: parent.verticalCenter
            text: content.filterText.length > 0 ? content.filterText : strings.t("search")
            color: content.filterText.length > 0 ? root.foreground : Util.alpha(root.foreground, 0.5)
            opacity: content.filterText.length > 0 ? 1 : 0.85
            font.family: content.fontFamily
            font.pixelSize: Style.font.title
            elide: Text.ElideRight
            wrapMode: Text.NoWrap
          }
        }

        Item {
          id: listArea
          width: parent.width
          height: Math.max(0, parent.height - content.headerHeight - content.searchHeight - content.footerHeight - content.contentSpacing * 3)
          clip: true

          ListView {
            id: historyList
            anchors.fill: parent
            clip: true
            model: displayModel
            spacing: Style.space(3)
            boundsBehavior: Flickable.StopAtBounds

            section.property: "day"
            section.criteria: ViewSection.FullString
            section.delegate: Item {
              required property string section

              width: ListView.view.width - content.listInset
              height: Style.space(30)

              Text {
                textFormat: Text.PlainText
                anchors.left: parent.left
                anchors.leftMargin: Style.space(4)
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Style.space(4)
                text: content.dayLabel(section)
                color: Util.alpha(root.foreground, 0.5)
                font.family: content.fontFamily
                font.pixelSize: Style.font.caption
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
                font.capitalization: Font.AllUppercase
              }
            }

            WheelHandler {
              acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
              target: null
              onWheel: function(event) {
                Util.wheelScroll(historyList, event, Style.space(96))
              }
            }

            delegate: CursorSurface {
              id: row

              required property int index
              required property string entryKey
              required property string app
              required property string appIcon
              required property string glyph
              required property string summary
              required property string body
              required property string fullText
              required property int urgency
              required property double ts
              required property string timeLabel
              required property string day

              readonly property bool critical: row.urgency === 2
              readonly property string iconSource: content.resolveIcon(row.appIcon, row.app)
              readonly property bool hasIcon: row.iconSource.length > 0 && rowIcon.status === Image.Ready
              readonly property color primaryColor: root.foreground
              readonly property color secondaryColor: Util.alpha(row.primaryColor, row.hasCursor ? 0.82 : 0.72)
              readonly property int horizontalPadding: Style.space(12)
              readonly property int verticalPadding: Style.space(8)

              width: ListView.view.width - content.listInset
              height: Math.max(Style.space(58), rowLayout.implicitHeight + row.verticalPadding * 2)
              radius: content.cornerRadius
              hasCursor: content.cursorActive && row.index === content.selectedIndex
              foreground: root.foreground
              accent: root.accent

              Row {
                id: rowLayout
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: row.horizontalPadding
                anchors.rightMargin: row.horizontalPadding
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(12)

                Item {
                  id: iconSlot
                  width: Style.space(36)
                  height: Style.space(36)

                  Rectangle {
                    anchors.fill: parent
                    radius: content.cornerRadius
                    color: Util.alpha(row.critical ? root.urgent : root.accent, 0.16)
                  }

                  Image {
                    id: rowIcon
                    anchors.fill: parent
                    anchors.margins: Style.space(4)
                    source: row.iconSource
                    sourceSize.width: width * Screen.devicePixelRatio
                    sourceSize.height: height * Screen.devicePixelRatio
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    smooth: true
                    visible: status === Image.Ready && row.iconSource.length > 0
                  }

                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    visible: !row.hasIcon
                    text: row.glyph.length > 0
                      ? row.glyph
                      : (row.app.length > 0 ? row.app.charAt(0).toUpperCase() : "?")
                    color: row.critical ? root.urgent : root.accent
                    font.family: content.fontFamily
                    font.pixelSize: row.glyph.length > 0 ? Style.font.iconLarge : Style.font.body
                    font.weight: Font.DemiBold
                  }
                }

                Column {
                  id: contentColumn
                  width: Math.max(Style.space(60), rowLayout.width - iconSlot.width - timeColumn.width - rowLayout.spacing * 2)
                  spacing: Style.space(2)

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: row.app
                    color: row.critical
                      ? root.urgent
                      : Util.alpha(row.primaryColor, row.hasCursor ? 0.9 : 0.62)
                    font.family: content.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    wrapMode: Text.NoWrap
                  }

                  Text {
                    textFormat: Text.PlainText
                    visible: text.length > 0
                    width: parent.width
                    text: row.summary
                    color: row.primaryColor
                    font.family: content.fontFamily
                    font.pixelSize: Style.font.title
                    font.weight: Font.DemiBold
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    maximumLineCount: 3
                    elide: Text.ElideRight
                  }

                  Text {
                    textFormat: Text.PlainText
                    visible: text.length > 0
                    width: parent.width
                    text: row.body
                    color: row.secondaryColor
                    font.family: content.fontFamily
                    font.pixelSize: Style.font.body
                    wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                    maximumLineCount: 6
                    elide: Text.ElideRight
                    lineHeight: 1.15
                  }
                }

                Column {
                  id: timeColumn
                  width: Math.max(timeText.implicitWidth, row.critical ? criticalTag.implicitWidth : 0)
                  spacing: Style.space(2)

                  Text {
                    id: timeText
                    textFormat: Text.PlainText
                    width: parent.width
                    horizontalAlignment: Text.AlignRight
                    text: row.timeLabel
                    color: Util.alpha(root.foreground, row.hasCursor ? 0.82 : 0.48)
                    font.family: content.fontFamily
                    font.pixelSize: Style.font.caption
                  }

                  Text {
                    id: criticalTag
                    textFormat: Text.PlainText
                    visible: row.critical
                    width: parent.width
                    horizontalAlignment: Text.AlignRight
                    text: strings.t("critical")
                    color: root.urgent
                    font.family: content.fontFamily
                    font.pixelSize: Style.font.caption
                    font.weight: Font.DemiBold
                  }
                }
              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onClicked: {
                  content.forceActiveFocus()
                  content.cursorActive = true
                  content.selectedIndex = row.index
                }
                onPositionChanged: function(mouse) {
                  content.selectFromPointer(row.index, row, mouse)
                }
              }
            }
          }

          // Slim scroll position indicator. The wheel and keyboard still do
          // the scrolling; this keeps the list's extent visible at a glance.
          Rectangle {
            id: scrollThumb
            readonly property real maxContentY: Math.max(0, historyList.contentHeight - historyList.height)
            readonly property real thumbHeight: Math.max(Style.space(24),
              historyList.height * Math.min(1, historyList.height / Math.max(1, historyList.contentHeight)))
            visible: historyList.contentHeight > historyList.height + 1
            z: 100
            anchors.right: parent.right
            anchors.rightMargin: Style.space(3)
            width: Style.space(4)
            height: Math.min(historyList.height, scrollThumb.thumbHeight)
            radius: width / 2
            color: Util.alpha(root.foreground, 0.3)
            y: scrollThumb.maxContentY > 0
              ? Math.max(0, Math.min(historyList.height - scrollThumb.height,
                  (historyList.contentY / scrollThumb.maxContentY) * (historyList.height - scrollThumb.height)))
              : 0
          }

          Column {
            visible: displayModel.count === 0
            anchors.centerIn: parent
            width: Math.max(0, parent.width - Style.space(64))
            spacing: Style.space(10)

            Text {
              textFormat: Text.PlainText
              anchors.horizontalCenter: parent.horizontalCenter
              text: "󰂚"
              color: root.accent
              opacity: 0.8
              font.family: content.fontFamily
              font.pixelSize: Style.font.displayLarge
              horizontalAlignment: Text.AlignHCenter
            }

            Text {
              textFormat: Text.PlainText
              width: parent.width
              text: content.entries.length === 0
                ? strings.t("empty")
                : strings.t("noMatches").arg(content.filterText)
              color: root.foreground
              opacity: 0.7
              font.family: content.fontFamily
              font.pixelSize: Style.font.title
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            }
          }
        }

        Item {
          id: footer
          width: parent.width
          height: content.footerHeight

          Text {
            id: countText
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: hintsText.left
            anchors.rightMargin: Style.spacing.md
            anchors.verticalCenter: parent.verticalCenter
            text: strings.tn("count", displayModel.count).arg(Commons.I18n.formatNumber(displayModel.count))
            color: root.foreground
            opacity: 0.55
            font.family: content.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Text {
            id: hintsText
            textFormat: Text.PlainText
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width * 0.7)
            horizontalAlignment: Text.AlignRight
            text: content.copied
              ? strings.t("copied")
              : (content.filterText.length > 0 ? strings.t("hintsFiltered") : strings.t("hints"))
            color: content.copied ? root.accent : root.foreground
            opacity: content.copied ? 1 : 0.55
            font.family: content.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideLeft
          }
        }
      }
    }
  }
}
