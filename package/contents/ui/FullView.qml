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
    Layout.minimumHeight: Kirigami.Units.gridUnit * 12
    Layout.preferredHeight: content.implicitHeight + Kirigami.Units.largeSpacing * 2
    collapseMarginsHint: true

    // Two-step confirmation for risky actions (unlock, wake, garage).
    property string armed: ""
    Timer { id: disarm; interval: 4000; onTriggered: full.armed = "" }
    function confirm(key, needed) {
        if (!needed || armed === key) { armed = ""; return true }
        armed = key; disarm.restart(); return false
    }

    function fmt(v, digits, u) { return isNaN(v) ? "–" : Number(v).toFixed(digits) + (u ? " " + u : "") }
    function cap(s) { return s ? s.charAt(0).toUpperCase() + s.slice(1) : "" }
    readonly property color dimText: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.65)

    // ---------- light and dark ----------
    // "system" follows the Plasma theme. The sun/moon button (or Settings) picks Breeze light or
    // dark for this widget alone: its own colours over the theme's, and its own background.
    readonly property string appearance: Plasmoid.configuration.appearance || "system"
    readonly property bool override: appearance === "light" || appearance === "dark"
    readonly property bool systemDark: Kirigami.ColorUtils.brightnessForColor(root.Kirigami.Theme.backgroundColor) === Kirigami.ColorUtils.Dark
    readonly property bool dark: appearance === "dark" || (appearance === "system" && systemDark)
    readonly property var pal: dark
        ? { bg: "#202326", alt: "#292c30", text: "#fcfcfc", disabled: "#6e7175", link: "#1d99f3", highlightedText: "#fcfcfc" }
        : { bg: "#eff0f1", alt: "#e3e5e7", text: "#232629", disabled: "#a0a1a3", link: "#2980b9", highlightedText: "#ffffff" }
    // undefined resets a colour to the theme's when following the system.
    Kirigami.Theme.inherit: !override
    Kirigami.Theme.backgroundColor: override ? pal.bg : undefined
    Kirigami.Theme.alternateBackgroundColor: override ? pal.alt : undefined
    Kirigami.Theme.textColor: override ? pal.text : undefined
    Kirigami.Theme.disabledTextColor: override ? pal.disabled : undefined
    Kirigami.Theme.linkColor: override ? pal.link : undefined
    Kirigami.Theme.highlightColor: override ? "#3daee9" : undefined
    Kirigami.Theme.highlightedTextColor: override ? pal.highlightedText : undefined
    Kirigami.Theme.positiveTextColor: override ? "#27ae60" : undefined
    Kirigami.Theme.neutralTextColor: override ? "#f67400" : undefined
    Kirigami.Theme.negativeTextColor: override ? "#da4453" : undefined
    Kirigami.Theme.focusColor: override ? "#3daee9" : undefined
    Kirigami.Theme.hoverColor: override ? "#3daee9" : undefined
    Rectangle {
        visible: full.override
        anchors.fill: parent
        radius: Kirigami.Units.cornerRadius
        color: Kirigami.Theme.backgroundColor
    }

    // About, from the info button in the footer: shown over the panel, which keeps its size.
    property bool showAbout: false
    Connections {
        target: root
        function onExpandedChanged() { if (!root.expanded) full.showAbout = false }
    }


    // ---------- not connected states ----------
    PlasmaExtras.PlaceholderMessage {
        id: placeholder
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 2
        visible: !root.hasData
        readonly property bool needsSetup: root.connState === "notoken" || root.connState === "setup"
        iconName: needsSetup ? "configure" : root.connState === "error" ? "dialog-warning" : "car"
        text: needsSetup ? i18n("Connect your Tesla")
            : root.connState === "error" ? i18n("Can't connect to %1", root.sourceName)
            : i18n("Connecting to %1…", root.sourceName)
        explanation: root.lastError
        helpfulAction: QQC2.Action {
            icon.name: placeholder.needsSetup ? "configure" : "view-refresh"
            text: placeholder.needsSetup ? i18n("Open Settings…") : i18n("Retry")
            onTriggered: {
                if (placeholder.needsSetup)
                    Plasmoid.internalAction("configure").trigger()
                else root.reconnect()
            }
        }
    }

    ColumnLayout {
        id: content
        visible: root.hasData
        opacity: full.showAbout ? 0 : 1
        enabled: !full.showAbout
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Kirigami.Units.largeSpacing }
        spacing: Kirigami.Units.smallSpacing * 2

        // ---------- header ----------
        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                spacing: 0
                Layout.fillWidth: true
                RowLayout {
                    Kirigami.Heading { level: 2; text: root.carName }
                    Rectangle {
                        visible: root.awake || root.asleep || root.usingCache
                        Layout.preferredWidth: stateLbl.implicitWidth + Kirigami.Units.largeSpacing
                        Layout.preferredHeight: stateLbl.implicitHeight + 2
                        radius: height / 2
                        color: root.awake ? Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.18)
                                          : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.1)
                        PlasmaComponents3.Label {
                            id: stateLbl
                            anchors.centerIn: parent
                            text: root.awake && !root.usingCache ? i18n("Online")
                                : root.usingCache ? i18n("Last known · %1 old", root.ago(root.dataAsOf))
                                : root.stale ? i18n("Asleep · data %1 old", root.ago(root.dataAsOf))
                                : i18n("Asleep")
                            font: Kirigami.Theme.smallFont
                        }
                    }
                }
                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    text: root.statusLine
                    color: full.dimText
                    elide: Text.ElideRight
                }
            }
            // Same as the Mac and Windows apps: power icon and "Wake", highlighted while
            // it waits for the confirming second click.
            SoftButton {
                visible: !root.awake && root.has("button", "wake")
                icon.name: "system-shutdown"
                text: full.armed === "wake" ? i18n("Wake?") : i18n("Wake")
                checked: full.armed === "wake"
                enabled: root.connState === "live" && !root.isBusy("wake")
                onClicked: if (full.confirm("wake", true)) root.wake()
                PlasmaComponents3.ToolTip { text: i18n("Wake the car to refresh its data (click twice)") }
            }
            // Sun in light, moon in dark: switches to the other one.
            SoftButton {
                accent: true
                icon.name: full.dark ? "weather-clear-night-symbolic" : "weather-clear-symbolic"
                icon.color: Kirigami.Theme.highlightColor
                display: QQC2.AbstractButton.IconOnly
                text: full.dark ? i18n("Switch to light mode") : i18n("Switch to dark mode")
                leftPadding: Kirigami.Units.smallSpacing * 1.5
                rightPadding: Kirigami.Units.smallSpacing * 1.5
                onClicked: Plasmoid.configuration.appearance = full.dark ? "light" : "dark"
                PlasmaComponents3.ToolTip { text: parent.text }
            }
            PlasmaComponents3.ToolButton {
                icon.name: "configure"
                onClicked: Plasmoid.internalAction("configure").trigger()
                PlasmaComponents3.ToolTip { text: i18n("Configure…") }
            }
        }

        PlasmaComponents3.TabBar {
            id: tabs
            Layout.fillWidth: true
            PlasmaComponents3.TabButton { text: i18n("Overview") }
            PlasmaComponents3.TabButton { text: i18n("Climate") }
            PlasmaComponents3.TabButton { text: i18n("Schedule") }
            PlasmaComponents3.TabButton { text: i18n("History") }
            PlasmaComponents3.TabButton { text: i18n("Map"); enabled: Plasmoid.configuration.showMap }
        }

        StackLayout {
            Layout.fillWidth: true
            currentIndex: tabs.currentIndex

            // ======================= OVERVIEW =======================
            ColumnLayout {
                spacing: Kirigami.Units.largeSpacing

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.largeSpacing
                    opacity: root.stale ? 0.7 : 1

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
                            PlasmaComponents3.Label { Layout.alignment: Qt.AlignHCenter; text: root.fmtRange; opacity: 0.8 }
                            PlasmaComponents3.Label {
                                Layout.alignment: Qt.AlignHCenter
                                visible: !isNaN(root.chargeLimit)
                                text: i18n("limit %1%", Math.round(root.chargeLimit))
                                font: Kirigami.Theme.smallFont
                                opacity: 0.6
                            }
                        }
                    }

                    CarRender {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Kirigami.Units.gridUnit * 9
                        source: root.carImage
                        rev: root.rev
                        carColor: root.paint
                        locked: root.locked
                        known: root.bodyKnown
                        plugged: root.pluggedIn
                        charging: root.charging
                        sentry: root.sentry
                        openings: root.openings
                        tireUnit: root.unit("sensor", "tire_pressure_front_left") || "psi"
                        tireWarn: root.warnings.some(w => w.indexOf("tire") >= 0)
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

                Kirigami.InlineMessage {
                    Layout.fillWidth: true
                    visible: root.warnings.length > 0
                    type: Kirigami.MessageType.Warning
                    text: root.warnings.join(" · ")
                    actions: root.hotCabin ? [coolAction] : []
                    Kirigami.Action { id: coolAction; text: i18n("Cool it down"); icon.name: "temperature-normal"; onTriggered: root.climateOnNow() }
                }

                // charging
                Kirigami.AbstractCard {
                    Layout.fillWidth: true
                    Kirigami.Theme.inherit: full.override     // cards use the desktop's View colours otherwise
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
                            elide: Text.ElideRight
                            text: {
                                const s = root.chargingState
                                const left = root.untilIso(root.sv("sensor", "time_to_full_charge"))
                                const fc = root.fastCharging ? " · " + root.fastCharger : ""
                                if (root.charging) return i18n("Charging") + fc + (left ? " · " + i18n("%1 left", left) : "")
                                if (s === "complete") return i18n("Charge complete")
                                if (s === "stopped") return i18n("Plugged in · stopped")
                                if (s === "no_power") return i18n("Plugged in · no power")
                                return i18n("Plugged in")
                            }
                        }
                        StatLabel { label: i18n("Power"); value: full.fmt(root.num("sensor", "charger_power"), 1, "kW") }
                        StatLabel { label: i18n("Added"); value: full.fmt(root.energyAdded, 1, "kWh") }
                        StatLabel {
                            label: i18n("Cost")
                            value: root.costApplies ? "≈ " + root.money(root.sessionCost) : root.fastCharging ? i18n("Billed by Tesla") : i18n("Away")
                        }
                        StatLabel { label: i18n("Rate"); value: full.fmt(root.num("sensor", "charge_rate"), 0, root.unit("sensor", "charge_rate")) }
                        RowLayout {
                            Layout.columnSpan: 4
                            Layout.fillWidth: true
                            PlasmaComponents3.Label { text: i18n("Limit"); opacity: 0.7 }
                            PlasmaComponents3.Slider {
                                id: limitSlider
                                Layout.fillWidth: true
                                // Full 0-100 track so the knob sits where the % is;
                                // Tesla's minimum limit is 50, so it won't go below.
                                from: 0; to: 100; stepSize: 1
                                value: isNaN(root.chargeLimit) ? 80 : root.chargeLimit
                                onMoved: if (value < 50) value = 50
                                onPressedChanged: if (!pressed && value !== root.chargeLimit) root.setChargeLimit(value)
                            }
                            PlasmaComponents3.Label { text: Math.round(limitSlider.value) + "%"; Layout.minimumWidth: Kirigami.Units.gridUnit * 2 }
                            SoftButton {
                                text: root.charging ? i18n("Stop") : i18n("Start")
                                icon.name: root.charging ? "media-playback-stop" : "media-playback-start"
                                enabled: root.chargingState !== "disconnected" && root.chargingState !== "complete"
                                onClicked: root.toggleCharging()
                            }
                        }
                    }
                }

                // driving / navigation
                Kirigami.AbstractCard {
                    Layout.fillWidth: true
                    Kirigami.Theme.inherit: full.override     // cards use the desktop's View colours otherwise
                    visible: root.driving || root.ok(root.sv("sensor", "time_to_arrival"))
                    contentItem: ColumnLayout {
                        PlasmaComponents3.Label {
                            visible: root.ok(root.sv("sensor", "destination"))
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            font.bold: true
                            text: i18n("To %1", root.sv("sensor", "destination"))
                        }
                        RowLayout {
                            spacing: Kirigami.Units.largeSpacing
                            StatLabel { label: i18n("Speed"); value: full.fmt(root.num("sensor", "speed"), 0, root.unit("sensor", "speed")) }
                            StatLabel { label: i18n("Power"); value: full.fmt(root.num("sensor", "power"), 0, "kW") }
                            StatLabel { label: i18n("Arrival"); value: root.untilIso(root.sv("sensor", "time_to_arrival")) || "–" }
                            StatLabel { label: i18n("On arrival"); value: full.fmt(root.num("sensor", "state_of_charge_at_arrival"), 0, "%") }
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 4
                    columnSpacing: Kirigami.Units.largeSpacing
                    opacity: root.stale ? 0.7 : 1
                    StatLabel { label: i18n("Inside"); value: full.fmt(root.insideTemp, 0, root.tempUnit) }
                    StatLabel { label: i18n("Outside"); value: full.fmt(root.num("sensor", "outside_temperature"), 0, root.tempUnit) }
                    StatLabel {
                        label: i18n("Climate")
                        value: !root.climateOn ? i18n("Off")
                            : (root.climatePreset !== "off" ? full.cap(root.climatePreset) + " · " : "") + full.fmt(root.targetTemp, 0, "°")
                    }
                    StatLabel {
                        label: root.has("sensor", "odometer") && root.ok(root.sv("sensor", "odometer")) ? i18n("Odometer") : i18n("Sentry")
                        value: root.ok(root.sv("sensor", "odometer")) ? Number(root.num("sensor", "odometer")).toLocaleString(Qt.locale(), "f", 0) + " " + root.unit("sensor", "odometer")
                            : (root.sentry ? i18n("On") : i18n("Off"))
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 3
                    uniformCellWidths: true
                    columnSpacing: Kirigami.Units.smallSpacing
                    rowSpacing: Kirigami.Units.smallSpacing

                    // Lock state known: one toggle. Unknown (car hasn't reported since
                    // an HA reload): offer both, so the car is never uncontrollable.
                    ActionButton {
                        visible: root.bodyKnown
                        text: root.locked ? (full.armed === "unlock" ? i18n("Confirm unlock") : i18n("Unlock")) : i18n("Lock")
                        icon.name: root.locked ? "object-unlocked" : "object-locked"
                        busyKey: "lock"
                        onClicked: if (!root.locked || full.confirm("unlock", Plasmoid.configuration.confirmUnlock)) root.toggleLock()
                    }
                    ActionButton {
                        visible: !root.bodyKnown
                        text: i18n("Lock")
                        icon.name: "object-locked"
                        busyKey: "lock"
                        onClicked: root.callService("lock", "lock", root.eid("lock", "lock"), null, "lock")
                    }
                    ActionButton {
                        visible: !root.bodyKnown
                        text: full.armed === "unlock" ? i18n("Confirm unlock") : i18n("Unlock")
                        icon.name: "object-unlocked"
                        busyKey: "lock"
                        onClicked: if (full.confirm("unlock", Plasmoid.configuration.confirmUnlock))
                                       root.callService("lock", "unlock", root.eid("lock", "lock"), null, "lock")
                    }
                    ActionButton {
                        text: root.climateOn ? i18n("Climate off") : i18n("Climate on")
                        icon.name: "temperature-normal"
                        busyKey: "climate"
                        onClicked: root.toggleClimate()
                    }
                    ActionButton {
                        text: root.sentry ? i18n("Sentry off") : i18n("Sentry on")
                        icon.name: "camera-video"
                        busyKey: "sentry"
                        onClicked: root.toggleSentry()
                    }
                    ActionButton {
                        text: root.sv("cover", "charge_port_door") === "open" ? i18n("Close port") : i18n("Open port")
                        icon.name: "battery-full-charging"
                        busyKey: "port"
                        onClicked: root.toggleChargePort()
                    }
                    // Frunk can only be opened remotely (it's closed by hand).
                    ActionButton {
                        readonly property bool isOpen: root.bodyKnown && root.sv("cover", "frunk") === "open"
                        text: isOpen ? i18n("Frunk open") : full.armed === "frunk" ? i18n("Confirm frunk") : i18n("Open frunk")
                        icon.name: "go-up"
                        busyKey: "frunk"
                        enabled: root.connState === "live" && !root.isBusy("frunk") && !isOpen
                        onClicked: if (full.confirm("frunk", true))
                                       root.callService("cover", "open_cover", root.eid("cover", "frunk"), null, "frunk")
                    }
                    // Power liftgate: open and close. State unknown -> offer both.
                    ActionButton {
                        readonly property bool isOpen: root.bodyKnown && root.sv("cover", "trunk") === "open"
                        visible: root.bodyKnown
                        text: isOpen ? i18n("Close trunk") : full.armed === "trunk" ? i18n("Confirm trunk") : i18n("Open trunk")
                        icon.name: isOpen ? "go-down" : "go-up"
                        busyKey: "trunk"
                        onClicked: {
                            if (isOpen) root.callService("cover", "close_cover", root.eid("cover", "trunk"), null, "trunk")
                            else if (full.confirm("trunk", true)) root.callService("cover", "open_cover", root.eid("cover", "trunk"), null, "trunk")
                        }
                    }
                    ActionButton {
                        visible: !root.bodyKnown
                        text: full.armed === "trunk" ? i18n("Confirm trunk") : i18n("Open trunk")
                        icon.name: "go-up"
                        busyKey: "trunk"
                        onClicked: if (full.confirm("trunk", true))
                                       root.callService("cover", "open_cover", root.eid("cover", "trunk"), null, "trunk")
                    }
                    ActionButton {
                        visible: !root.bodyKnown
                        text: i18n("Close trunk")
                        icon.name: "go-down"
                        busyKey: "trunk"
                        onClicked: root.callService("cover", "close_cover", root.eid("cover", "trunk"), null, "trunk")
                    }
                    ActionButton {
                        text: i18n("Flash lights")
                        icon.name: "flashlight-on"
                        busyKey: "flash"
                        onClicked: root.flashLights()
                    }
                    ActionButton {
                        visible: root.nearHome && root.has("button", "homelink")
                        text: full.armed === "garage" ? i18n("Confirm garage") : i18n("Garage")
                        icon.name: "go-home"
                        busyKey: "homelink"
                        onClicked: if (full.confirm("garage", true)) root.homelink()
                    }
                }
            }

            // ======================= CLIMATE =======================
            ColumnLayout {
                spacing: Kirigami.Units.largeSpacing

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.largeSpacing
                    ColumnLayout {
                        spacing: 0
                        PlasmaComponents3.Label { text: i18n("Inside"); font: Kirigami.Theme.smallFont; color: full.dimText }
                        Kirigami.Heading {
                            level: 1
                            text: full.fmt(root.insideTemp, 0, "") + "°"
                            color: root.hotCabin ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
                        }
                        PlasmaComponents3.Label {
                            text: i18n("Outside %1", full.fmt(root.num("sensor", "outside_temperature"), 0, "") + "°")
                            color: full.dimText
                        }
                    }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents3.ToolButton {
                        icon.name: "value-decrease"
                        enabled: root.connState === "live" && !isNaN(root.targetTemp) && !root.isBusy("temp")
                        onClicked: root.setTemp(root.targetTemp - 1)
                        PlasmaComponents3.ToolTip { text: i18n("Cooler") }
                    }
                    ColumnLayout {
                        spacing: 0
                        PlasmaComponents3.Label { Layout.alignment: Qt.AlignHCenter; text: i18n("Set to"); font: Kirigami.Theme.smallFont; color: full.dimText }
                        Kirigami.Heading { Layout.alignment: Qt.AlignHCenter; level: 1; text: full.fmt(root.targetTemp, 0, "") + "°" }
                    }
                    PlasmaComponents3.ToolButton {
                        icon.name: "value-increase"
                        enabled: root.connState === "live" && !isNaN(root.targetTemp) && !root.isBusy("temp")
                        onClicked: root.setTemp(root.targetTemp + 1)
                        PlasmaComponents3.ToolTip { text: i18n("Warmer") }
                    }
                    PlasmaComponents3.Switch {
                        checked: root.climateOn
                        enabled: root.connState === "live" && !root.isBusy("climate")
                        onToggled: root.toggleClimate()
                        PlasmaComponents3.ToolTip { text: root.climateOn ? i18n("Turn climate off") : i18n("Turn climate on") }
                    }
                }

                Kirigami.InlineMessage {
                    Layout.fillWidth: true
                    visible: root.hotCabin
                    type: Kirigami.MessageType.Error
                    text: i18n("Cabin is above %1 with climate off.", Math.round(root.hotThreshold) + root.tempUnit)
                    actions: [Kirigami.Action { text: i18n("Cool it down"); icon.name: "temperature-normal"; onTriggered: root.climateOnNow() }]
                }

                PlasmaComponents3.Label { text: i18n("Mode"); font: Kirigami.Theme.smallFont; color: full.dimText }
                RowLayout {
                    Layout.fillWidth: true
                    uniformCellSizes: true
                    spacing: Kirigami.Units.smallSpacing
                    Repeater {
                        model: [["off", i18n("Normal"), "temperature-normal"], ["keep", i18n("Keep"), "chronometer"],
                                ["dog", i18n("Dog"), "weather-clear-night"], ["camp", i18n("Camp"), "weather-few-clouds-night"]]
                        SoftButton {
                            Layout.fillWidth: true
                            visible: modelData[0] === "off" || (root.attr("climate", "climate", "preset_modes") || []).indexOf(modelData[0]) >= 0
                            text: modelData[1]
                            icon.name: modelData[2]
                            checkable: true
                            checked: root.climateOn && root.climatePreset === modelData[0]
                            enabled: root.connState === "live" && !root.isBusy("climate")
                            onClicked: root.setPreset(modelData[0])
                        }
                    }
                }

                PlasmaComponents3.Label { text: i18n("Heaters"); font: Kirigami.Theme.smallFont; color: full.dimText }
                GridLayout {
                    Layout.fillWidth: true
                    columns: 4
                    uniformCellWidths: true
                    columnSpacing: Kirigami.Units.smallSpacing
                    rowSpacing: Kirigami.Units.smallSpacing
                    Repeater {
                        model: [["seat_heater_front_left", i18n("Driver seat")], ["seat_heater_front_right", i18n("Passenger")],
                                ["steering_wheel_heater", i18n("Wheel")]]
                        DetailButton {
                            Layout.fillWidth: true
                            visible: root.has("select", modelData[0]) || root.has("switch", modelData[0])
                            readonly property string level: root.heaterLevel(modelData[0])
                            text: modelData[1]
                            detail: root.ok(level) ? full.cap(level) : "–"
                            checkable: true
                            checked: root.ok(level) && level !== "off"
                            enabled: root.connState === "live" && !root.isBusy(modelData[0])
                            onClicked: root.cycleSelect(modelData[0])
                            PlasmaComponents3.ToolTip { text: i18n("Click to cycle off → low → medium → high") }
                        }
                    }
                    DetailButton {
                        Layout.fillWidth: true
                        text: i18n("Defrost")
                        detail: root.isOn("switch", "defrost") ? i18n("On") : i18n("Off")
                        checkable: true
                        checked: root.isOn("switch", "defrost")
                        enabled: root.connState === "live" && !root.isBusy("defrost")
                        onClicked: root.toggleDefrost()
                    }
                }
                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    visible: !root.awake
                    wrapMode: Text.Wrap
                    font: Kirigami.Theme.smallFont
                    color: full.dimText
                    text: i18n("The car is asleep; any climate command will wake it.")
                }
            }

            // ======================= SCHEDULE =======================
            ScheduleView {
                Layout.fillWidth: true
            }

            // ======================= HISTORY =======================
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing
                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents3.Label { text: i18n("Battery level"); font.bold: true; Layout.fillWidth: true }
                    PlasmaComponents3.BusyIndicator {
                        visible: root.historyLoading
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small; Layout.preferredWidth: Layout.preferredHeight
                    }
                    PlasmaComponents3.ToolButton { text: i18n("24 h"); checkable: true; checked: root.historyHours === 24; onClicked: root.loadHistory(24) }
                    PlasmaComponents3.ToolButton { text: i18n("7 days"); checkable: true; checked: root.historyHours === 168; onClicked: root.loadHistory(168) }
                }
                HistoryGraph {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Kirigami.Units.gridUnit * 10
                    series: root.history
                    hours: root.historyHours
                    limit: root.chargeLimit
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.largeSpacing
                    readonly property var pts: root.history.battery
                    readonly property real used: {
                        let u = 0
                        for (let i = 1; i < pts.length; i++) if (pts[i].v < pts[i - 1].v) u += pts[i - 1].v - pts[i].v
                        return u
                    }
                    readonly property real gained: {
                        let g = 0
                        for (let i = 1; i < pts.length; i++) if (pts[i].v > pts[i - 1].v) g += pts[i].v - pts[i - 1].v
                        return g
                    }
                    StatLabel { label: i18n("Used"); value: Math.round(parent.used) + "%" }
                    StatLabel { label: i18n("Charged"); value: Math.round(parent.gained) + "%" }
                    StatLabel { label: i18n("Sessions"); value: String(root.history.charging.length) }
                    StatLabel {
                        label: i18n("Last session")
                        value: isNaN(root.energyAdded) ? "–" : full.fmt(root.energyAdded, 1, "kWh") + (root.atHome ? " · " + root.money(root.costOf(root.energyAdded)) : "")
                    }
                }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Rectangle {
                        width: Kirigami.Units.gridUnit * 0.8; height: width * 0.6
                        color: Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.3)
                    }
                    PlasmaComponents3.Label { text: i18n("charging"); font: Kirigami.Theme.smallFont; color: full.dimText }
                    Item { Layout.fillWidth: true }
                    PlasmaComponents3.Label {
                        text: i18n("Home rate %1%2/kWh", root.currency, Number(root.rate).toFixed(2))
                        font: Kirigami.Theme.smallFont; color: full.dimText
                    }
                }
            }

            // ======================= MAP =======================
            ColumnLayout {
                spacing: Kirigami.Units.smallSpacing
                MapView {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Kirigami.Units.gridUnit * 12
                    tiles: root.mapTiles
                    lat: root.lat
                    lon: root.lon
                    paint: root.paint
                }
                RowLayout {
                    Layout.fillWidth: true
                    ColumnLayout {
                        spacing: 0
                        Layout.fillWidth: true
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            font.bold: true
                            elide: Text.ElideRight
                            text: root.locationLabel || i18n("Unknown location")
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            font: Kirigami.Theme.smallFont
                            color: full.dimText
                            text: {
                                if (isNaN(root.lat)) return ""
                                let s = root.lat.toFixed(5) + ", " + root.lon.toFixed(5)
                                if (!root.atHome && !isNaN(root.homeDistance)) {
                                    const km = root.rangeUnit === "km", d = root.homeDistance / (km ? 1000 : 1609.34)
                                    s += " · " + i18n("%1 %2 from home", d < 10 ? d.toFixed(1) : Math.round(d), km ? "km" : "mi")
                                }
                                return s
                            }
                        }
                    }
                    SoftButton {
                        icon.name: "internet-services"
                        text: i18n("Google Maps")
                        enabled: !isNaN(root.lat)
                        onClicked: Qt.openUrlExternally("https://www.google.com/maps?q=" + root.lat + "," + root.lon)
                    }
                }
            }
        }

        // ---------- footer ----------
        RowLayout {
            Layout.fillWidth: true
            opacity: 0.6
            PlasmaComponents3.ToolButton {
                icon.name: "help-about"
                icon.width: Kirigami.Units.iconSizes.small
                icon.height: Kirigami.Units.iconSizes.small
                display: QQC2.AbstractButton.IconOnly
                text: i18n("About Tesla Status")
                padding: 2
                onClicked: full.showAbout = true
                PlasmaComponents3.ToolTip { text: parent.text }
            }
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
                    if (root.stale) return i18n("data from %1 ago", root.ago(root.dataAsOf))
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

    // ---------- about ----------
    ColumnLayout {
        id: aboutView
        visible: full.showAbout
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Kirigami.Units.largeSpacing }
        spacing: Kirigami.Units.smallSpacing
        RowLayout {
            Layout.fillWidth: true
            PlasmaComponents3.ToolButton {
                id: back
                icon.name: "go-previous"
                text: i18n("Back")
                onClicked: full.showAbout = false
            }
            Kirigami.Heading {
                level: 4
                text: i18n("About")
                Layout.fillWidth: true
                Layout.rightMargin: back.width
                horizontalAlignment: Text.AlignHCenter
            }
        }
        Kirigami.Separator { Layout.fillWidth: true }
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: Kirigami.Units.gridUnit
            Layout.preferredWidth: Kirigami.Units.gridUnit * 3.5
            Layout.preferredHeight: Layout.preferredWidth
            radius: 15
            color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.09)
            Kirigami.Icon { anchors.centerIn: parent; source: "car"; width: Kirigami.Units.iconSizes.medium; height: width }
        }
        Kirigami.Heading { level: 2; text: i18n("Tesla Status"); Layout.alignment: Qt.AlignHCenter }
        PlasmaComponents3.Label { text: i18n("Version %1", Plasmoid.metaData.version); color: full.dimText; Layout.alignment: Qt.AlignHCenter }
        Kirigami.Separator { Layout.fillWidth: true; Layout.topMargin: Kirigami.Units.largeSpacing; Layout.bottomMargin: Kirigami.Units.smallSpacing }
        PlasmaComponents3.Label { text: i18n("DEVELOPER"); font: Kirigami.Theme.smallFont; color: full.dimText; Layout.alignment: Qt.AlignHCenter }
        PlasmaComponents3.Label { text: "Christopher Martin"; font.bold: true; Layout.alignment: Qt.AlignHCenter }
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: Kirigami.Units.smallSpacing
            Repeater {
                model: [["github", "GitHub", "https://github.com/c85"], ["linkedin", "LinkedIn", "https://www.linkedin.com/in/chrismartin30/"]]
                SoftButton {
                    required property var modelData
                    text: modelData[1]
                    onClicked: Qt.openUrlExternally(modelData[2])
                    contentItem: RowLayout {
                        spacing: Kirigami.Units.smallSpacing
                        BrandLogo { name: modelData[0]; color: Kirigami.Theme.textColor; size: 15; Layout.preferredWidth: 15; Layout.preferredHeight: 15 }
                        PlasmaComponents3.Label { text: modelData[1] }
                    }
                    PlasmaComponents3.ToolTip { text: modelData[2] }
                }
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

    // A label with its current state below it in a dimmer colour, so the state
    // reads as secondary to what the button controls (like the Mac and Windows apps).
    component DetailButton: SoftButton {
        id: db
        property string detail
        contentItem: ColumnLayout {
            spacing: 0
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: db.text
            }
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: db.detail
                color: full.dimText
            }
        }
    }

    component ActionButton: SoftButton {
        property string busyKey
        Layout.fillWidth: true
        enabled: root.connState === "live" && !root.isBusy(busyKey)
        display: QQC2.AbstractButton.TextBesideIcon
    }
}
