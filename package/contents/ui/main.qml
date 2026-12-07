import QtQuick
import QtQuick.Layouts
import QtWebSockets
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

PlasmoidItem {
    id: root

    // ---------- configuration ----------
    readonly property string haUrl: (Plasmoid.configuration.haUrl || "").replace(/\/+$/, "")
    readonly property string prefix: Plasmoid.configuration.vehiclePrefix || "my_car"
    readonly property string wsUrl: haUrl.replace(/^http/, "ws") + "/api/websocket"

    // ---------- connection state ----------
    property string token: ""
    property string connState: "init"      // init | notoken | connecting | auth | live | error
    property string lastError: ""
    property int msgId: 1
    property int subId: -1
    property var pending: ({})             // id -> callback

    // ---------- entity store ----------
    property var st: ({})                  // entity_id -> {s, a, lc, lu}
    property int rev: 0
    property real now: Date.now() / 1000

    // ---------- entity helpers (read rev so bindings refresh) ----------
    function eid(domain, key) { return domain + "." + prefix + "_" + key }
    function ent(domain, key) { rev; return st[eid(domain, key)] }
    function sv(domain, key) { const e = ent(domain, key); return e ? String(e.s) : "" }
    function ok(v) { return v !== "" && v !== "unknown" && v !== "unavailable" }
    function num(domain, key) { const v = sv(domain, key); return ok(v) ? Number(v) : NaN }
    function attr(domain, key, name) { const e = ent(domain, key); return e && e.a ? e.a[name] : undefined }
    function unit(domain, key) { return attr(domain, key, "unit_of_measurement") || "" }
    function isOn(domain, key) { return sv(domain, key) === "on" }

    readonly property var watched: [
        ["binary_sensor", ["status", "charge_cable", "user_present",
            "front_driver_window", "front_passenger_window", "rear_driver_window", "rear_passenger_window",
            "front_driver_door", "rear_driver_door", "front_passenger_door", "rear_passenger_door"]],
        ["climate", ["climate"]],
        ["cover", ["windows", "charge_port_door", "frunk", "trunk"]],
        ["device_tracker", ["location", "route"]],
        ["lock", ["lock", "charge_cable_lock"]],
        ["number", ["charge_limit", "charge_current"]],
        ["sensor", ["charging", "battery_level", "usable_battery_level", "charge_energy_added", "charger_power",
            "charger_voltage", "charger_current", "charge_rate", "battery_range", "estimate_battery_range",
            "inside_temperature", "outside_temperature", "distance_to_arrival", "time_to_full_charge",
            "time_to_arrival", "shift_state", "speed", "power", "odometer",
            "tire_pressure_front_left", "tire_pressure_front_right", "tire_pressure_rear_left", "tire_pressure_rear_right"]],
        ["switch", ["sentry_mode", "defrost", "charge"]],
        ["select", ["seat_heater_front_left", "seat_heater_front_right", "steering_wheel_heater"]],
        ["update", ["update"]],
        ["button", ["flash_lights", "honk_horn", "wake"]]
    ]
    function watchedIds() {
        let out = []
        for (const [d, keys] of watched) for (const k of keys) out.push(eid(d, k))
        return out
    }

    // ---------- derived vehicle model ----------
    readonly property string carName: {
        const f = attr("sensor", "battery_level", "friendly_name")
        return f ? f.replace(/\s*Battery level$/i, "") : prefix.charAt(0).toUpperCase() + prefix.slice(1)
    }
    readonly property bool hasData: rev >= 0 && ent("sensor", "battery_level") !== undefined
    readonly property real battery: num("sensor", "battery_level")
    readonly property real range: num("sensor", "battery_range")
    readonly property string rangeUnit: unit("sensor", "battery_range") || "mi"
    readonly property string fmtRange: isNaN(range) ? "" : Math.round(range) + " " + rangeUnit
    readonly property real chargeLimit: num("number", "charge_limit")
    readonly property string chargingState: sv("sensor", "charging")
    readonly property bool charging: chargingState === "charging" || chargingState === "starting"
    readonly property bool pluggedIn: isOn("binary_sensor", "charge_cable") || (ok(chargingState) && chargingState !== "disconnected")
    readonly property bool awake: isOn("binary_sensor", "status")
    readonly property string shift: sv("sensor", "shift_state")
    readonly property bool driving: shift === "d" || shift === "r" || shift === "n" || shift === "D" || shift === "R" || shift === "N"
    readonly property bool locked: sv("lock", "lock") === "locked"
    readonly property bool sentry: isOn("switch", "sentry_mode")
    readonly property bool climateOn: ok(sv("climate", "climate")) && sv("climate", "climate") !== "off"
    readonly property string climatePreset: attr("climate", "climate", "preset_mode") || "off"
    readonly property bool userPresent: isOn("binary_sensor", "user_present")
    readonly property string locationState: sv("device_tracker", "location")
    readonly property string locationLabel: {
        if (!ok(locationState)) return ""
        if (locationState === "home") return i18n("Home")
        if (locationState === "not_home") return i18n("Away")
        return locationState.charAt(0).toUpperCase() + locationState.slice(1)
    }
    readonly property bool atHome: locationState === "home"

    readonly property string activity: {
        if (!hasData) return ""
        if (driving) return i18n("Driving")
        if (charging) return i18n("Charging")
        if (chargingState === "complete") return i18n("Charge complete")
        return i18n("Parked")
    }
    readonly property real activitySince: {
        const e = charging || chargingState === "complete" ? ent("sensor", "charging") : ent("device_tracker", "location")
        return e ? e.lc : 0
    }
    function ago(ts) {
        if (!ts) return ""
        const s = Math.max(0, now - ts)
        if (s < 60) return i18n("now")
        if (s < 3600) return Math.floor(s / 60) + "m"
        if (s < 86400) return Math.floor(s / 3600) + "h"
        return Math.floor(s / 86400) + "d"
    }
    function untilIso(iso) {
        if (!ok(iso || "")) return ""
        const m = Math.round((Date.parse(iso) / 1000 - now) / 60)
        if (isNaN(m) || m < 0) return ""
        return m >= 60 ? i18n("%1 h %2 min", Math.floor(m / 60), m % 60) : i18n("%1 min", m)
    }
    readonly property string statusLine: [activity, locationLabel, ago(activitySince)].filter(x => x).join(" · ")

    readonly property var openings: {
        rev
        const names = {
            front_driver_door: i18n("Driver door"), front_passenger_door: i18n("Passenger door"),
            rear_driver_door: i18n("Rear left door"), rear_passenger_door: i18n("Rear right door"),
            front_driver_window: i18n("Driver window"), front_passenger_window: i18n("Passenger window"),
            rear_driver_window: i18n("Rear left window"), rear_passenger_window: i18n("Rear right window")
        }
        let out = []
        for (const k in names) if (isOn("binary_sensor", k)) out.push({ key: k, label: names[k] })
        if (sv("cover", "frunk") === "open") out.push({ key: "frunk", label: i18n("Frunk") })
        if (sv("cover", "trunk") === "open") out.push({ key: "trunk", label: i18n("Trunk") })
        if (sv("cover", "charge_port_door") === "open" && !pluggedIn) out.push({ key: "charge_port", label: i18n("Charge port") })
        return out
    }
    readonly property var warnings: {
        let w = openings.map(o => i18n("%1 open", o.label))
        if (hasData && ok(sv("lock", "lock")) && !locked && !userPresent) w.push(i18n("Unlocked with nobody inside"))
        for (const t of ["front_left", "front_right", "rear_left", "rear_right"]) {
            const p = num("sensor", "tire_pressure_" + t)
            const u = unit("sensor", "tire_pressure_" + t)
            if (!isNaN(p) && ((u === "psi" && p < 36) || (u === "bar" && p < 2.5)))
                w.push(i18n("Low tire pressure (%1)", t.replace("_", " ")))
        }
        return w
    }

    // ---------- plasmoid presentation ----------
    Plasmoid.icon: "car"
    Plasmoid.status: warnings.length > 0 ? PlasmaCore.Types.NeedsAttentionStatus : PlasmaCore.Types.ActiveStatus
    toolTipMainText: carName
    toolTipSubText: {
        if (connState === "notoken") return i18n("No Home Assistant token found in the keyring")
        if (!hasData) return i18n("Connecting to Home Assistant…")
        let parts = [Math.round(battery) + "%"]
        if (!isNaN(range)) parts.push(Math.round(range) + " " + rangeUnit)
        if (statusLine) parts.push(statusLine)
        return parts.join(" · ") + (warnings.length ? "\n⚠ " + warnings.join(", ") : "")
    }
    switchWidth: Kirigami.Units.gridUnit * 14
    switchHeight: Kirigami.Units.gridUnit * 14

    compactRepresentation: CompactView {}
    fullRepresentation: FullView {}

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Reconnect")
            icon.name: "view-refresh"
            onTriggered: root.reconnect()
        },
        PlasmaCore.Action {
            text: i18n("Open in Home Assistant")
            icon.name: "internet-services"
            onTriggered: Qt.openUrlExternally(root.haUrl)
        }
    ]

    // ---------- token from Secret Service ----------
    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        property var handlers: ({})
        onNewData: (source, data) => {
            const h = handlers[source]
            delete handlers[source]
            disconnectSource(source)
            if (h) h(data["exit code"], (data["stdout"] || "").trim(), data["stderr"] || "")
        }
        function run(cmd, cb) {
            handlers[cmd] = cb
            connectSource(cmd)
        }
    }
    function shq(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }
    function loadToken() {
        connState = "init"
        exec.run("secret-tool lookup service " + shq(Plasmoid.configuration.secretService || "plasma-tesla-ha"), (code, out) => {
            if (code === 0 && out.length > 20) {
                token = out
                connect()
            } else {
                token = ""
                connState = "notoken"
                lastError = i18n("No token in keyring (service \"%1\")", Plasmoid.configuration.secretService)
            }
        })
    }
    function notify(title, body, icon) {
        exec.run("notify-send -a " + shq(carName) + " -i " + shq(icon || "car") + " " + shq(title) + " " + shq(body), null)
    }

    // ---------- Home Assistant websocket ----------
    WebSocket {
        id: ws
        active: false
        url: root.wsUrl
        onTextMessageReceived: message => root.onMessage(JSON.parse(message))
        onStatusChanged: () => {
            if (ws.status === WebSocket.Error) {
                root.lastError = ws.errorString
                root.connState = "error"
                retry.restart()
            } else if (ws.status === WebSocket.Closed && root.connState !== "init") {
                if (root.connState !== "error") root.connState = "error"
                retry.restart()
            }
        }
    }
    Timer { id: retry; interval: 15000; onTriggered: root.connect() }
    Timer { interval: 30000; running: true; repeat: true; onTriggered: root.now = Date.now() / 1000 }
    // HA pings keep the socket honest; if it goes quiet for long, reconnect.
    Timer {
        interval: 60000; running: root.connState === "live"; repeat: true
        onTriggered: root.send({ type: "ping" }, null)
    }

    function connect() {
        if (!token) { loadToken(); return }
        connState = "connecting"
        ws.active = false
        ws.active = true
    }
    function reconnect() { ws.active = false; loadToken() }
    function send(obj, cb) {
        if (ws.status !== WebSocket.Open) return -1
        if (obj.type !== "auth") {
            obj.id = msgId++
            if (cb) pending[obj.id] = cb
        }
        ws.sendTextMessage(JSON.stringify(obj))
        return obj.id
    }
    function onMessage(m) {
        switch (m.type) {
        case "auth_required":
            connState = "auth"
            send({ type: "auth", access_token: token })
            break
        case "auth_invalid":
            connState = "error"
            lastError = i18n("Home Assistant rejected the token")
            ws.active = false
            break
        case "auth_ok":
            st = ({})
            subId = send({ type: "subscribe_entities", entity_ids: watchedIds() }, null)
            connState = "live"
            lastError = ""
            break
        case "event":
            if (m.id === subId) applyEvent(m.event)
            break
        case "result":
            if (pending[m.id]) { pending[m.id](m.success, m.error); delete pending[m.id] }
            if (!m.success && m.error) lastError = m.error.message || ""
            break
        }
    }
    function applyEvent(ev) {
        if (ev.a) for (const id in ev.a) {
            const x = ev.a[id]
            st[id] = { s: x.s, a: x.a || {}, lc: x.lc, lu: x.lu || x.lc }
        }
        if (ev.c) for (const id in ev.c) {
            const cur = st[id]
            if (!cur) continue
            const p = ev.c[id]["+"]
            if (p) {
                if (p.s !== undefined) cur.s = p.s
                if (p.a) Object.assign(cur.a, p.a)
                if (p.lc !== undefined) { cur.lc = p.lc; cur.lu = p.lc }
                if (p.lu !== undefined) cur.lu = p.lu
            }
            const r = ev.c[id]["-"]
            if (r && r.a) for (const k of r.a) delete cur.a[k]
        }
        if (ev.r) for (const id of ev.r) delete st[id]
        rev++
        checkNotifications()
    }

    // ---------- actions ----------
    property string busy: ""
    function callService(domain, service, entity, data, label) {
        busy = label || service
        const msg = { type: "call_service", domain: domain, service: service, target: { entity_id: entity } }
        if (data) msg.service_data = data
        send(msg, (success, err) => {
            busy = ""
            if (!success) notify(i18n("Command failed"), err && err.message ? err.message : service, "dialog-error")
        })
    }
    function toggleLock() { callService("lock", locked ? "unlock" : "lock", eid("lock", "lock"), null, "lock") }
    function toggleClimate() { callService("climate", climateOn ? "turn_off" : "turn_on", eid("climate", "climate"), null, "climate") }
    function setPreset(p) { callService("climate", "set_preset_mode", eid("climate", "climate"), { preset_mode: p }, "climate") }
    function toggleSentry() { callService("switch", sentry ? "turn_off" : "turn_on", eid("switch", "sentry_mode"), null, "sentry") }
    function flashLights() { callService("button", "press", eid("button", "flash_lights"), null, "flash") }
    function toggleChargePort() {
        callService("cover", sv("cover", "charge_port_door") === "open" ? "close_cover" : "open_cover", eid("cover", "charge_port_door"), null, "port")
    }
    function toggleCharging() { callService("switch", charging ? "turn_off" : "turn_on", eid("switch", "charge"), null, "charge") }
    function setChargeLimit(v) { callService("number", "set_value", eid("number", "charge_limit"), { value: v }, "limit") }

    // ---------- notifications ----------
    property string prevCharging: ""
    property real openSince: 0
    property bool openNotified: false
    function checkNotifications() {
        if (!hasData) return
        const cs = chargingState
        if (Plasmoid.configuration.notifyChargeDone && prevCharging === "charging" && cs !== "charging" && ok(cs)) {
            if (cs === "complete")
                notify(i18n("Charging complete"), i18n("%1 is at %2% (%3 %4)", carName, Math.round(battery), Math.round(range), rangeUnit), "battery-full-charging")
            else if (battery < chargeLimit - 1)
                notify(i18n("Charging stopped"), i18n("%1 stopped at %2% — limit is %3%", carName, Math.round(battery), Math.round(chargeLimit)), "battery-caution")
        }
        if (ok(cs)) prevCharging = cs

        const bad = !atHome && !userPresent && (openings.length > 0 || (ok(sv("lock", "lock")) && !locked))
        if (bad) {
            if (!openSince) openSince = Date.now() / 1000
        } else {
            openSince = 0
            openNotified = false
        }
    }
    Timer {
        interval: 60000; running: true; repeat: true
        onTriggered: {
            if (Plasmoid.configuration.notifyLeftOpen && root.openSince && !root.openNotified
                    && Date.now() / 1000 - root.openSince > 600) {
                root.openNotified = true
                root.notify(i18n("%1 needs attention", root.carName), root.warnings.join("\n"), "dialog-warning")
            }
        }
    }

    // reconnect when the config changes
    onHaUrlChanged: if (connState !== "init") reconnect()
    onPrefixChanged: if (connState === "live") reconnect()
    Connections {
        target: Plasmoid.configuration
        function onSecretServiceChanged() { root.reconnect() }
    }

    Component.onCompleted: loadToken()
}
