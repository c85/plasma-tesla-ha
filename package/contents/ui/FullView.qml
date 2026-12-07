import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

PlasmaExtras.Representation {
    id: full

    Layout.minimumWidth: Kirigami.Units.gridUnit * 20
    Layout.preferredWidth: Kirigami.Units.gridUnit * 23
    Layout.minimumHeight: Kirigami.Units.gridUnit * 24
    Layout.preferredHeight: content.implicitHeight + Kirigami.Units.largeSpacing * 2
    collapseMarginsHint: true

    property bool unlockArmed: false
    Timer { id: disarm; interval: 4000; onTriggered: full.unlockArmed = false }

    function fmt(v, digits, u) { return isNaN(v) ? "–" : Number(v).toFixed(digits) + (u ? " " + u : "") }

    // ---------- not connected states ----------
    PlasmaExtras.PlaceholderMessage {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 2
        visible: !root.hasData
        iconName: root.connState === "notoken" || root.connState === "error" ? "dialog-warning" : "car"
        text: root.connState === "notoken" ? i18n("No Home Assistant token")
            : root.connState === "error" ? i18n("Can't reach Home Assistant")
            : i18n("Connecting…")
        explanation: root.lastError
        helpfulAction: QQC2.Action {
            icon.name: "view-refresh"
            text: i18n("Retry")
            onTriggered: root.reconnect()
        }
    }

    ColumnLayout {
        id: content
        visible: root.hasData
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Kirigami.Units.largeSpacing }
        spacing: Kirigami.Units.largeSpacing

        // ---------- header ----------
        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                spacing: 0
                Layout.fillWidth: true
                RowLayout {
                    Kirigami.Heading { level: 2; text: root.carName }
                    Rectangle {
                        Layout.preferredWidth: stateLbl.implicitWidth + Kirigami.Units.largeSpacing
                        Layout.preferredHeight: stateLbl.implicitHeight + 2
                        radius: height / 2
                        color: root.awake ? Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.18)
                                          : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.1)
                        PlasmaComponents3.Label {
                            id: stateLbl
                            anchors.centerIn: parent
                            text: root.awake ? i18n("Online") : i18n("Asleep")
                            font: Kirigami.Theme.smallFont
                        }
                    }
                }
                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    text: root.statusLine
                    opacity: 0.75
                    elide: Text.ElideRight
                }
            }
            PlasmaComponents3.ToolButton {
                icon.name: "mark-location"
                visible: root.attr("device_tracker", "location", "latitude") !== undefined
                onClicked: Qt.openUrlExternally("https://www.google.com/maps?q=" + root.attr("device_tracker", "location", "latitude") + "," + root.attr("device_tracker", "location", "longitude"))
                PlasmaComponents3.ToolTip { text: i18n("Show on map") }
            }
            PlasmaComponents3.ToolButton {
                icon.name: "configure"
                onClicked: Plasmoid.internalAction("configure").trigger()
                PlasmaComponents3.ToolTip { text: i18n("Configure…") }
            }
        }

        // ---------- battery ring + car ----------
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            Item {
                Layout.preferredWidth: Kirigami.Units.gridUnit * 9
                Layout.preferredHeight: Kirigami.Units.gridUnit * 9
                BatteryRing {
                    anchors.fill: parent
                    level: isNaN(root.battery) ? 0 : root.battery
                    limit: root.chargeLimit
                    charging: root.charging
                }
                ColumnLayout {
                    anchors.centerIn: parent
                    spacing: 0
                    Kirigami.Heading {
                        Layout.alignment: Qt.AlignHCenter
                        level: 1
                        text: isNaN(root.battery) ? "–" : Math.round(root.battery) + "%"
                    }
                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.fmtRange
                        opacity: 0.8
                    }
                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        visible: !isNaN(root.chargeLimit)
                        text: i18n("limit %1%", Math.round(root.chargeLimit))
                        font: Kirigami.Theme.smallFont
                        opacity: 0.6
                    }
                }
            }

            CarTopView {
                Layout.fillWidth: true
                Layout.preferredHeight: Kirigami.Units.gridUnit * 9
                rev: root.rev
                locked: root.locked
                plugged: root.pluggedIn
                charging: root.charging
                open: {
                    let o = {}
                    for (const x of root.openings) o[x.key] = true
                    return o
                }
                tires: {
                    root.rev
                    let t = {}
                    const m = { fl: "front_left", fr: "front_right", rl: "rear_left", rr: "rear_right" }
                    for (const k in m) {
                        const v = root.num("sensor", "tire_pressure_" + m[k])
                        if (!isNaN(v)) t[k] = v.toFixed(root.unit("sensor", "tire_pressure_" + m[k]) === "bar" ? 1 : 0)
                    }
                    return t
                }
            }
        }

        // ---------- warnings ----------
        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: root.warnings.length > 0
            type: Kirigami.MessageType.Warning
            text: root.warnings.join(" · ")
        }

        // ---------- charging ----------
        Kirigami.AbstractCard {
            Layout.fillWidth: true
            visible: root.pluggedIn
            contentItem: GridLayout {
                columns: 4
                columnSpacing: Kirigami.Units.largeSpacing
                rowSpacing: Kirigami.Units.smallSpacing
                Kirigami.Icon { source: "battery-full-charging"; Layout.preferredWidth: Kirigami.Units.iconSizes.small; Layout.preferredHeight: Layout.preferredWidth }
                PlasmaComponents3.Label {
                    Layout.columnSpan: 3
                    Layout.fillWidth: true
                    font.bold: true
                    text: {
                        const s = root.chargingState
                        const left = root.untilIso(root.sv("sensor", "time_to_full_charge"))
                        if (root.charging) return i18n("Charging") + (left ? " · " + i18n("%1 left", left) : "")
                        if (s === "complete") return i18n("Charge complete")
                        if (s === "stopped") return i18n("Plugged in · stopped")
                        if (s === "no_power") return i18n("Plugged in · no power")
                        return i18n("Plugged in")
                    }
                }
                StatLabel { label: i18n("Power"); value: full.fmt(root.num("sensor", "charger_power"), 1, "kW") }
                StatLabel { label: i18n("Added"); value: full.fmt(root.num("sensor", "charge_energy_added"), 1, "kWh") }
                StatLabel { label: i18n("Rate"); value: full.fmt(root.num("sensor", "charge_rate"), 0, root.unit("sensor", "charge_rate")) }
                StatLabel { label: i18n("Current"); value: full.fmt(root.num("sensor", "charger_current"), 0, "A") + " · " + full.fmt(root.num("sensor", "charger_voltage"), 0, "V") }
                RowLayout {
                    Layout.columnSpan: 4
                    Layout.fillWidth: true
                    PlasmaComponents3.Label { text: i18n("Limit"); opacity: 0.7 }
                    PlasmaComponents3.Slider {
                        id: limitSlider
                        Layout.fillWidth: true
                        from: 50; to: 100; stepSize: 1
                        value: isNaN(root.chargeLimit) ? 80 : root.chargeLimit
                        onPressedChanged: if (!pressed && value !== root.chargeLimit) root.setChargeLimit(value)
                    }
                    PlasmaComponents3.Label { text: Math.round(limitSlider.value) + "%"; Layout.minimumWidth: Kirigami.Units.gridUnit * 2 }
                    PlasmaComponents3.Button {
                        text: root.charging ? i18n("Stop") : i18n("Start")
                        icon.name: root.charging ? "media-playback-stop" : "media-playback-start"
                        enabled: root.chargingState !== "disconnected" && root.chargingState !== "complete"
                        onClicked: root.toggleCharging()
                    }
                }
            }
        }

        // ---------- driving / navigation ----------
        Kirigami.AbstractCard {
            Layout.fillWidth: true
            visible: root.driving || root.ok(root.sv("sensor", "time_to_arrival"))
            contentItem: RowLayout {
                spacing: Kirigami.Units.largeSpacing
                StatLabel { label: i18n("Speed"); value: full.fmt(root.num("sensor", "speed"), 0, root.unit("sensor", "speed")) }
                StatLabel { label: i18n("Power"); value: full.fmt(root.num("sensor", "power"), 0, "kW") }
                StatLabel { label: i18n("Arrival"); value: root.untilIso(root.sv("sensor", "time_to_arrival")) || "–" }
                StatLabel { label: i18n("Distance"); value: full.fmt(root.num("sensor", "distance_to_arrival"), 0, root.unit("sensor", "distance_to_arrival")) }
            }
        }

        // ---------- climate & stats ----------
        GridLayout {
            Layout.fillWidth: true
            columns: 4
            columnSpacing: Kirigami.Units.largeSpacing
            StatLabel { label: i18n("Inside"); value: full.fmt(root.num("sensor", "inside_temperature"), 0, root.unit("sensor", "inside_temperature")) }
            StatLabel { label: i18n("Outside"); value: full.fmt(root.num("sensor", "outside_temperature"), 0, root.unit("sensor", "outside_temperature")) }
            StatLabel {
                label: i18n("Climate")
                value: !root.climateOn ? i18n("Off")
                    : (root.climatePreset !== "off" ? root.climatePreset.charAt(0).toUpperCase() + root.climatePreset.slice(1) + " · " : "")
                      + full.fmt(root.attr("climate", "climate", "temperature"), 0, "°")
            }
            StatLabel {
                label: root.ok(root.sv("sensor", "odometer")) ? i18n("Odometer") : i18n("Sentry")
                value: root.ok(root.sv("sensor", "odometer")) ? full.fmt(root.num("sensor", "odometer"), 0, root.unit("sensor", "odometer"))
                    : (root.sentry ? i18n("On") : i18n("Off"))
            }
        }

        // ---------- actions ----------
        GridLayout {
            Layout.fillWidth: true
            columns: 3
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            ActionButton {
                text: root.locked ? (full.unlockArmed ? i18n("Confirm unlock") : i18n("Unlock")) : i18n("Lock")
                icon.name: root.locked ? "object-unlocked" : "object-locked"
                checked: full.unlockArmed
                busyKey: "lock"
                onClicked: {
                    if (root.locked && Plasmoid.configuration.confirmUnlock && !full.unlockArmed) {
                        full.unlockArmed = true; disarm.restart(); return
                    }
                    full.unlockArmed = false
                    root.toggleLock()
                }
            }
            ActionButton {
                text: root.climateOn ? i18n("Climate off") : i18n("Climate on")
                icon.name: "temperature-normal"
                checked: root.climateOn
                busyKey: "climate"
                onClicked: root.toggleClimate()
            }
            ActionButton {
                text: i18n("Sentry")
                icon.name: "camera-video"
                checked: root.sentry
                busyKey: "sentry"
                onClicked: root.toggleSentry()
            }
            ActionButton {
                text: i18n("Dog mode")
                icon.name: "weather-clear-night"
                checked: root.climatePreset === "dog"
                busyKey: "climate"
                visible: (root.attr("climate", "climate", "preset_modes") || []).indexOf("dog") >= 0
                onClicked: root.setPreset(checked ? "off" : "dog")
            }
            ActionButton {
                text: root.sv("cover", "charge_port_door") === "open" ? i18n("Close port") : i18n("Open port")
                icon.name: "battery-full-charging"
                busyKey: "port"
                onClicked: root.toggleChargePort()
            }
            ActionButton {
                text: i18n("Flash lights")
                icon.name: "flashlight-on"
                busyKey: "flash"
                checkable: false
                onClicked: root.flashLights()
            }
        }

        // ---------- footer ----------
        RowLayout {
            Layout.fillWidth: true
            opacity: 0.6
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                font: Kirigami.Theme.smallFont
                elide: Text.ElideRight
                text: {
                    const v = root.attr("update", "update", "installed_version")
                    const latest = root.attr("update", "update", "latest_version")
                    let s = v ? i18n("Software %1", v) : ""
                    if (root.sv("update", "update") === "on" && latest) s += " · " + i18n("%1 available", latest)
                    return s
                }
            }
            PlasmaComponents3.Label {
                font: Kirigami.Theme.smallFont
                text: {
                    root.rev
                    let t = 0
                    for (const id in root.st) if (id.indexOf("." + root.prefix + "_") > 0 && root.st[id].lu > t) t = root.st[id].lu
                    return t ? i18n("updated %1 ago", root.ago(t)).replace("now ago", "just now") : ""
                }
            }
            Rectangle {
                width: Kirigami.Units.smallSpacing * 1.5; height: width; radius: width / 2
                color: root.connState === "live" ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.negativeTextColor
            }
        }
    }

    component StatLabel: ColumnLayout {
        property string label
        property string value
        spacing: 0
        Layout.fillWidth: true
        PlasmaComponents3.Label { text: label; font: Kirigami.Theme.smallFont; opacity: 0.65 }
        PlasmaComponents3.Label { text: value; elide: Text.ElideRight; Layout.fillWidth: true }
    }

    component ActionButton: PlasmaComponents3.Button {
        property string busyKey
        Layout.fillWidth: true
        checkable: false
        enabled: root.connState === "live" && root.busy !== busyKey
        display: QQC2.AbstractButton.TextBesideIcon
    }
}
