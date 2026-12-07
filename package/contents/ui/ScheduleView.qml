import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

// Schedule tab: charging windows and departure (preconditioning) times.
ColumnLayout {
    id: view
    spacing: Kirigami.Units.smallSpacing

    readonly property var model: root.schedules
    property var editing: null              // a copy of the schedule being edited
    property bool confirmDelete: false
    readonly property color dimText: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.65)

    function fmtTime(min) {
        if (min === null || min === undefined || isNaN(min)) return "–"
        const m = ((min % 1440) + 1440) % 1440
        return Qt.formatTime(new Date(2000, 0, 1, Math.floor(m / 60), m % 60), Qt.locale().timeFormat(Locale.ShortFormat))
    }
    function fmtDays(bits, oneTime) {
        if (oneTime) return i18n("Once")
        bits = bits & 127
        if (bits === 127) return i18n("Every day")
        if (bits === 62) return i18n("Weekdays")
        if (bits === 65) return i18n("Weekends")
        if (bits === 0) return i18n("No days")
        return model.daysList(bits).map(i => Qt.locale().dayName(i, Locale.ShortFormat)).join(" ")
    }
    function summary(s) {
        if (s.kind === "precondition") return i18n("Ready by %1", fmtTime(s.time))
        if (s.start !== null && s.end !== null) return fmtTime(s.start) + " – " + fmtTime(s.end)
        if (s.start !== null) return i18n("Start %1", fmtTime(s.start))
        if (s.end !== null) return i18n("Finish by %1", fmtTime(s.end))
        return "–"
    }
    function placeLabel(s) {
        if (root.isHA) return s.homeOnly ? i18n("At home") : ""
        if (isNaN(s.lat) || s.lat === undefined) return ""
        const z = root.st["zone.home"]
        if (z && z.a && root.schedules.rest.distance(s.lat, s.lon, z.a.latitude, z.a.longitude) < 300) return i18n("Home")
        return i18n("Other location")
    }
    function edit(s) { editing = Object.assign({}, s); confirmDelete = false }

    // Load when the tab is first shown, and when the connection comes back.
    Component.onCompleted: if (visible && !model.loaded) model.refresh()
    onVisibleChanged: if (visible && !model.loaded && !model.loading) model.refresh()
    Connections {
        target: root
        function onConnStateChanged() { if (view.visible && root.connState === "live" && !view.model.loaded) view.model.refresh() }
    }

    // ---------------------------------------------------------------- note
    PlasmaComponents3.Label {
        Layout.fillWidth: true
        visible: !view.editing
        wrapMode: Text.Wrap
        font: Kirigami.Theme.smallFont
        color: view.dimText
        text: root.isHA
            ? i18n("Run by Home Assistant automations, not the car's own schedules, so they won't appear in the Tesla app. Leave scheduled charging off in the app so the two don't conflict.")
            : i18n("The car's own schedules, the same ones the Tesla app shows.")
    }
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: view.model.error !== ""
        type: Kirigami.MessageType.Warning
        text: view.model.error
        actions: [
            Kirigami.Action {
                visible: !root.isHA && !root.awake
                text: i18n("Wake car")
                icon.name: "system-run"
                onTriggered: { root.wake(); wakeRetry.restart() }
            },
            Kirigami.Action { text: i18n("Retry"); icon.name: "view-refresh"; onTriggered: view.model.refresh() }
        ]
    }
    Timer { id: wakeRetry; interval: 30000; onTriggered: view.model.refresh() }

    // ---------------------------------------------------------------- lists
    Repeater {
        model: view.editing ? [] : [
            ["charge", i18n("Charging"), "battery-full-charging", view.model.charge],
            ["precondition", i18n("Departure"), "temperature-normal", view.model.precondition]
        ]
        delegate: ColumnLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                Kirigami.Icon { source: modelData[2]; Layout.preferredWidth: Kirigami.Units.iconSizes.small; Layout.preferredHeight: width }
                PlasmaComponents3.Label { text: modelData[1]; font.bold: true; Layout.fillWidth: true }
                PlasmaComponents3.ToolButton {
                    icon.name: "list-add"
                    text: i18n("Add")
                    enabled: root.connState === "live" && view.model.loaded && modelData[3].length < view.model.maxPerKind
                    onClicked: view.edit(view.model.blank(modelData[0]))
                }
            }
            PlasmaComponents3.Label {
                visible: view.model.loaded && modelData[3].length === 0
                text: modelData[0] === "charge" ? i18n("No charging schedules") : i18n("No departure schedules")
                color: view.dimText
                font: Kirigami.Theme.smallFont
            }
            Repeater {
                model: modelData[3]
                delegate: Rectangle {
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: row.implicitHeight + Kirigami.Units.smallSpacing * 2
                    radius: Kirigami.Units.cornerRadius
                    color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.06)
                    opacity: modelData.enabled ? 1 : 0.6
                    RowLayout {
                        id: row
                        anchors { fill: parent; margins: Kirigami.Units.smallSpacing; leftMargin: Kirigami.Units.largeSpacing }
                        ColumnLayout {
                            spacing: 0
                            Layout.fillWidth: true
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: view.summary(modelData)
                                font.bold: true
                            }
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                font: Kirigami.Theme.smallFont
                                color: view.dimText
                                text: [modelData.name, view.fmtDays(modelData.days, modelData.oneTime), view.placeLabel(modelData)].filter(x => x).join(" · ")
                            }
                        }
                        PlasmaComponents3.BusyIndicator {
                            visible: view.model.busyId === String(modelData.id)
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small; Layout.preferredHeight: width
                        }
                        PlasmaComponents3.Switch {
                            checked: modelData.enabled
                            enabled: view.model.busyId === ""
                            onToggled: view.model.setEnabled(modelData, checked)
                            PlasmaComponents3.ToolTip { text: checked ? i18n("On") : i18n("Off") }
                        }
                        PlasmaComponents3.ToolButton {
                            icon.name: "document-edit"
                            enabled: view.model.busyId === ""
                            onClicked: view.edit(modelData)
                            PlasmaComponents3.ToolTip { text: i18n("Edit") }
                        }
                    }
                }
            }
        }
    }
    RowLayout {
        visible: !view.editing && view.model.loading
        PlasmaComponents3.BusyIndicator { Layout.preferredWidth: Kirigami.Units.iconSizes.small; Layout.preferredHeight: width }
        PlasmaComponents3.Label { text: i18n("Loading schedules…"); color: view.dimText }
    }

    // ---------------------------------------------------------------- editor
    ColumnLayout {
        visible: !!view.editing
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        readonly property var e: view.editing || ({})
        readonly property bool isCharge: e.kind === "charge"

        PlasmaComponents3.Label {
            font.bold: true
            text: parent.e.id === null
                ? (parent.isCharge ? i18n("New charging schedule") : i18n("New departure schedule"))
                : (parent.isCharge ? i18n("Edit charging schedule") : i18n("Edit departure schedule"))
        }
        PlasmaComponents3.TextField {
            Layout.fillWidth: true
            text: parent.e.name || ""
            placeholderText: i18n("Name")
            maximumLength: 40
            onTextEdited: view.editing.name = text
        }
        // days, in the locale's week order
        RowLayout {
            spacing: 2
            Repeater {
                model: 7
                delegate: PlasmaComponents3.ToolButton {
                    required property int index
                    readonly property int day: (Qt.locale().firstDayOfWeek + index) % 7
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 2.2
                    text: Qt.locale().dayName(day, Locale.NarrowFormat)
                    checkable: true
                    checked: view.editing ? (view.editing.days & (1 << day)) !== 0 : false
                    onToggled: { view.editing.days = checked ? (view.editing.days | (1 << day)) : (view.editing.days & ~(1 << day)); view.editingChanged() }
                    PlasmaComponents3.ToolTip { text: Qt.locale().dayName(day, Locale.LongFormat) }
                }
            }
        }
        GridLayout {
            columns: 3
            columnSpacing: Kirigami.Units.largeSpacing
            rowSpacing: Kirigami.Units.smallSpacing
            // charge: start / end
            PlasmaComponents3.CheckBox {
                visible: parent.parent.isCharge
                text: i18n("Start at")
                checked: view.editing ? view.editing.start !== null : false
                onToggled: { view.editing.start = checked ? startSpin.value : null; view.editingChanged() }
            }
            TimeSpin {
                id: startSpin
                visible: parent.parent.isCharge
                enabled: view.editing ? view.editing.start !== null : false
                value: view.editing && view.editing.start !== null && view.editing.start !== undefined ? view.editing.start : 23 * 60
                onValueModified: view.editing.start = value
            }
            Item { visible: parent.parent.isCharge; Layout.fillWidth: true }
            PlasmaComponents3.CheckBox {
                visible: parent.parent.isCharge
                text: i18n("Stop at")
                checked: view.editing ? view.editing.end !== null : false
                onToggled: { view.editing.end = checked ? endSpin.value : null; view.editingChanged() }
            }
            TimeSpin {
                id: endSpin
                visible: parent.parent.isCharge
                enabled: view.editing ? view.editing.end !== null : false
                value: view.editing && view.editing.end !== null && view.editing.end !== undefined ? view.editing.end : 6 * 60
                onValueModified: view.editing.end = value
            }
            Item { visible: parent.parent.isCharge; Layout.fillWidth: true }
            // precondition: ready-by time (+ HA warm-up and temperature)
            PlasmaComponents3.Label { visible: !parent.parent.isCharge; text: i18n("Ready by") }
            TimeSpin {
                visible: !parent.parent.isCharge
                value: view.editing && view.editing.time !== undefined ? view.editing.time : 7 * 60 + 30
                onValueModified: view.editing.time = value
            }
            Item { visible: !parent.parent.isCharge; Layout.fillWidth: true }
            PlasmaComponents3.Label { visible: !parent.parent.isCharge && root.isHA; text: i18n("Warm up") }
            PlasmaComponents3.SpinBox {
                visible: !parent.parent.isCharge && root.isHA
                from: 5; to: 60; stepSize: 5
                value: view.editing && view.editing.lead ? view.editing.lead : 20
                textFromValue: (v, l) => i18n("%1 min", v)
                valueFromText: (t, l) => parseInt(t)
                onValueModified: view.editing.lead = value
            }
            Item { visible: !parent.parent.isCharge && root.isHA; Layout.fillWidth: true }
            PlasmaComponents3.CheckBox {
                id: setTemp
                visible: !parent.parent.isCharge && root.isHA
                text: i18n("Set to")
                checked: view.editing ? !isNaN(view.editing.temp) : false
                onToggled: { view.editing.temp = checked ? tempSpin.value / 2 : NaN; view.editingChanged() }
            }
            PlasmaComponents3.SpinBox {
                id: tempSpin
                visible: !parent.parent.isCharge && root.isHA
                enabled: setTemp.checked
                // half-degree steps, stored doubled
                from: Math.round((root.attr("climate", "climate", "min_temp") || 59) * 2)
                to: Math.round((root.attr("climate", "climate", "max_temp") || 82) * 2)
                stepSize: root.tempUnit === "°C" ? 1 : 2
                value: view.editing && !isNaN(view.editing.temp) ? Math.round(view.editing.temp * 2) : Math.round((isNaN(root.targetTemp) ? 70 : root.targetTemp) * 2)
                textFromValue: (v, l) => (v / 2) + root.tempUnit
                valueFromText: (t, l) => Math.round(parseFloat(t) * 2)
                onValueModified: view.editing.temp = value / 2
            }
            Item { visible: !parent.parent.isCharge && root.isHA; Layout.fillWidth: true }
        }
        PlasmaComponents3.CheckBox {
            visible: root.isHA
            text: i18n("Only when the car is at home")
            checked: view.editing ? !!view.editing.homeOnly : false
            onToggled: view.editing.homeOnly = checked
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            color: view.dimText
            text: {
                const e = view.editing
                if (!e) return ""
                if (root.isHA) {
                    if (e.kind === "charge") return e.end !== null
                        ? i18n("Home Assistant turns charging on at the start time and off at the stop time. The car still stops at its charge limit.")
                        : i18n("Home Assistant turns charging on at the start time; the car stops at its charge limit.")
                    return i18n("Home Assistant turns climate on before the departure time, and off again 30 minutes after it unless you're driving.")
                }
                const where = e.id === null || isNaN(e.lat) ? i18n("where the car is now (%1)", root.locationLabel || i18n("unknown location")) : view.placeLabel(e)
                return i18n("The car uses this schedule only at a location: %1.", where)
            }
        }
        RowLayout {
            Layout.fillWidth: true
            PlasmaComponents3.Button {
                text: view.confirmDelete ? i18n("Really delete?") : i18n("Delete")
                icon.name: "edit-delete"
                visible: view.editing && view.editing.id !== null
                enabled: view.model.busyId === ""
                onClicked: {
                    if (!view.confirmDelete) { view.confirmDelete = true; return }
                    view.model.remove(view.editing, ok => { if (ok) view.editing = null })
                }
            }
            Item { Layout.fillWidth: true }
            PlasmaComponents3.BusyIndicator {
                visible: view.model.busyId !== ""
                Layout.preferredWidth: Kirigami.Units.iconSizes.small; Layout.preferredHeight: width
            }
            PlasmaComponents3.Button {
                text: i18n("Cancel")
                onClicked: { view.editing = null; view.model.error = "" }
            }
            PlasmaComponents3.Button {
                text: i18n("Save")
                icon.name: "document-save"
                enabled: {
                    const e = view.editing
                    if (!e || view.model.busyId !== "" || !(e.name || "").trim() || (e.days & 127) === 0) return false
                    return e.kind !== "charge" || e.start !== null || e.end !== null
                }
                onClicked: {
                    let e = Object.assign({}, view.editing)
                    e.name = e.name.trim()
                    view.model.save(e, ok => { if (ok) view.editing = null })
                }
            }
        }
    }
}
