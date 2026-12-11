import QtQuick
import QtQuick.Layouts
import QtWebSockets
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support
import "DemoData.js" as Demo

PlasmoidItem {
    id: root

    // ---------- configuration ----------
    readonly property string haUrl: (Plasmoid.configuration.haUrl || "").replace(/\/+$/, "")
    // Data source: Home Assistant (websocket) or a cloud service (REST, see RestBackend).
    readonly property string backend: Plasmoid.configuration.backend || "ha"
    readonly property bool isHA: backend === "ha"
    readonly property string sourceName: isHA ? "Home Assistant" : backend === "tessie" ? "Tessie" : backend === "demo" ? "Demo" : "Teslemetry"
    // HA entity prefix: configured, else found automatically. Cloud sources use a fixed one.
    property string detectedPrefix: ""
    readonly property string prefix: isHA ? (Plasmoid.configuration.vehiclePrefix || detectedPrefix) : "car"
    readonly property string wsUrl: haUrl.replace(/^http/, "ws") + "/api/websocket"
    readonly property real rate: Plasmoid.configuration.electricityRate
    readonly property color paint: Plasmoid.configuration.paintColor || "#5f6266"
    property string homeDir: ""
    readonly property string cacheDir: homeDir ? homeDir + "/.cache/plasma-tesla-ha" : ""

    // ---------- connection state ----------
    property string token: ""
    property string connState: "init"      // init | setup | notoken | connecting | auth | live | error
    property string lastError: ""
    property int msgId: 1
    property int subId: -1
    property var pending: ({})             // id -> callback(success, resultOrError)

    // ---------- entity store ----------
    property var st: ({})                  // entity_id -> {s, a, lc, lu}
    property int rev: 0
    property real now: Date.now() / 1000

    // ---------- entity helpers (read rev so bindings refresh) ----------
    // The HA Tesla integrations (Tesla Fleet, Teslemetry, Tessie) name a few
    // entities differently; fall back to the alternative name when it's the one present.
    readonly property var aliases: ({
        "cover.windows": "vent_windows",
        "binary_sensor.preconditioning": "preconditioning_enabled",
        "switch.defrost": "defrost_mode",
        "select.seat_heater_front_left": "seat_heater_left",
        "select.seat_heater_front_right": "seat_heater_right"
    })
    function eid(domain, key) {
        const id = domain + "." + prefix + "_" + key
        const alt = aliases[domain + "." + key]
        if (alt && !(id in st) && !(id in lastKnown)) {
            const a = domain + "." + prefix + "_" + alt
            if ((a in st) || (a in lastKnown)) return a
        }
        return id
    }
    // Live state if it's real; otherwise the last real value HA recorded (after an
    // HA restart / integration reload Tesla entities stay "unknown" until the car
    // wakes, which can be hours). Fallback entries carry fallback: true.
    property var lastKnown: ({})           // entity_id -> {s, a, t}
    function cur(id) {
        const live = st[id]
        if (live && ok(String(live.s))) return live
        const lk = lastKnown[id]
        if (!lk) return live
        return { s: lk.s, a: Object.assign({}, live ? live.a : {}, lk.a), lc: lk.since || lk.t, lu: lk.t, fallback: true }
    }
    function ent(domain, key) { rev; return cur(eid(domain, key)) }
    function liveState(domain, key) { rev; const e = st[eid(domain, key)]; return e ? String(e.s) : "" }
    function sv(domain, key) { const e = ent(domain, key); return e ? String(e.s) : "" }
    function ok(v) { return v !== "" && v !== "unknown" && v !== "unavailable" }
    function num(domain, key) { const v = sv(domain, key); return ok(v) ? Number(v) : NaN }
    function attr(domain, key, name) { const e = ent(domain, key); return e && e.a ? e.a[name] : undefined }
    function unit(domain, key) { return attr(domain, key, "unit_of_measurement") || "" }
    function isOn(domain, key) { return sv(domain, key) === "on" }
    function has(domain, key) { return ent(domain, key) !== undefined }

    readonly property var watched: [
        ["binary_sensor", ["status", "charge_cable", "user_present", "preconditioning",
            "front_driver_window", "front_passenger_window", "rear_driver_window", "rear_passenger_window",
            "front_driver_door", "rear_driver_door", "front_passenger_door", "rear_passenger_door",
            "tire_pressure_warning_front_left", "tire_pressure_warning_front_right",
            "tire_pressure_warning_rear_left", "tire_pressure_warning_rear_right"]],
        ["climate", ["climate"]],
        ["cover", ["windows", "charge_port_door", "frunk", "trunk"]],
        ["device_tracker", ["location", "route"]],
        ["lock", ["lock", "charge_cable_lock"]],
        ["number", ["charge_limit", "charge_current"]],
        ["sensor", ["charging", "battery_level", "charge_energy_added", "charger_power",
            "charger_voltage", "charger_current", "charge_rate", "battery_range",
            "inside_temperature", "outside_temperature", "distance_to_arrival", "time_to_full_charge",
            "time_to_arrival", "shift_state", "speed", "power", "odometer", "destination",
            "state_of_charge_at_arrival", "traffic_delay", "fast_charger_type", "driver_temperature_setting",
            "tire_pressure_front_left", "tire_pressure_front_right", "tire_pressure_rear_left", "tire_pressure_rear_right"]],
        ["switch", ["sentry_mode", "defrost", "charge", "steering_wheel_heater"]],
        ["select", ["seat_heater_front_left", "seat_heater_front_right", "steering_wheel_heater"]],
        ["update", ["update"]],
        ["button", ["flash_lights", "honk_horn", "wake", "homelink"]]
    ]
    function domainKey(d, k) { return d + "." + prefix + "_" + k }
    function watchedIds() {
        let out = ["zone.home"]
        for (const [d, keys] of watched) for (const k of keys) {
            out.push(domainKey(d, k))
            const alt = aliases[d + "." + k]
            if (alt) out.push(domainKey(d, alt))
        }
        return out
    }

    // ---------- derived vehicle model ----------
    readonly property string carName: {
        const f = attr("sensor", "battery_level", "friendly_name")
        if (f) return f.replace(/\s*Battery level$/i, "")
        return isHA && prefix ? prefix.charAt(0).toUpperCase() + prefix.slice(1).replace(/_/g, " ") : "Tesla"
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
    readonly property string fastCharger: sv("sensor", "fast_charger_type")
    readonly property bool fastCharging: charging && ok(fastCharger) && !/^(<invalid>|none|mcsingle|)$/i.test(fastCharger)
    readonly property string statusState: sv("binary_sensor", "status")
    readonly property bool awake: statusState === "on"
    readonly property bool asleep: statusState === "off"
    // Tesla Fleet only refreshes vehicle data while the car is awake, so while it
    // sleeps every value is as old as the moment it fell asleep.
    readonly property bool usingCache: { const e = ent("sensor", "battery_level"); return !!(e && e.fallback) }
    readonly property real dataAsOf: {
        if (usingCache) {
            // Data is as old as the moment the car last went to sleep, if known.
            const z = lastKnown[eid("binary_sensor", "status")]
            if (z && z.s === "off") return z.since
            return ent("sensor", "battery_level").lu
        }
        const e = ent("binary_sensor", "status")
        return asleep && e ? e.lc : 0
    }
    readonly property bool stale: usingCache || (dataAsOf > 0 && now - dataAsOf > 1800)
    readonly property string shift: sv("sensor", "shift_state").toLowerCase()
    readonly property bool driving: shift === "d" || shift === "r" || shift === "n"
    readonly property bool locked: sv("lock", "lock") === "locked"
    readonly property bool sentry: isOn("switch", "sentry_mode")
    readonly property string climateState: sv("climate", "climate")
    readonly property bool climateOn: ok(climateState) && climateState !== "off"
    readonly property string climatePreset: attr("climate", "climate", "preset_mode") || "off"
    readonly property real targetTemp: { const t = attr("climate", "climate", "temperature"); return t === undefined || t === null ? NaN : Number(t) }
    readonly property real insideTemp: num("sensor", "inside_temperature")
    readonly property string tempUnit: unit("sensor", "inside_temperature") || "°F"
    readonly property bool userPresent: isOn("binary_sensor", "user_present")

    // ---------- location ----------
    readonly property real lat: { const v = attr("device_tracker", "location", "latitude"); return v === undefined || v === null ? NaN : v }
    readonly property real lon: { const v = attr("device_tracker", "location", "longitude"); return v === undefined || v === null ? NaN : v }
    readonly property string locationState: sv("device_tracker", "location")
    readonly property bool atHome: locationState === "home"
    readonly property real homeDistance: {
        rev
        const z = st["zone.home"]
        if (!z || !z.a || isNaN(lat)) return NaN
        const R = 6371000, toR = Math.PI / 180
        const dLat = (lat - z.a.latitude) * toR, dLon = (lon - z.a.longitude) * toR
        const a = Math.sin(dLat / 2) ** 2 + Math.cos(lat * toR) * Math.cos(z.a.latitude * toR) * Math.sin(dLon / 2) ** 2
        return 2 * R * Math.asin(Math.sqrt(a))
    }
    readonly property bool nearHome: !isNaN(homeDistance) && homeDistance <= Plasmoid.configuration.homelinkRadius
    property string streetName: ""
    readonly property string locationLabel: {
        if (!ok(locationState)) return streetName
        if (locationState === "home") return i18n("Home")
        if (locationState !== "not_home") return locationState.charAt(0).toUpperCase() + locationState.slice(1)
        return streetName || i18n("Away")
    }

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

    // ---------- charging cost ----------
    readonly property real energyAdded: num("sensor", "charge_energy_added")
    function costOf(kwh) { return isNaN(kwh) || !(rate > 0) ? NaN : kwh * rate }
    function money(v) { return isNaN(v) ? "–" : Number(v).toLocaleCurrencyString(Qt.locale()) }
    readonly property string currency: Qt.locale().currencySymbol(Locale.CurrencySymbol) || "$"
    // The hot-cabin threshold is stored in °F; compare in the car's unit.
    readonly property real hotThreshold: {
        const f = Plasmoid.configuration.hotCabinThreshold
        return tempUnit === "°C" ? (f - 32) * 5 / 9 : f
    }
    // The home rate only applies to charging at home, not Superchargers / elsewhere.
    readonly property bool costApplies: !fastCharging && atHome
    readonly property real sessionCost: costApplies ? costOf(energyAdded) : NaN

    // ---------- warnings ----------
    // After an HA restart/reload the Tesla entities are "unknown" until the car next
    // reports; covers then read as "open". Ignore open/close data until it's real.
    readonly property bool bodyKnown: ok(liveState("lock", "lock"))
    readonly property var openings: {
        rev
        if (!bodyKnown) return []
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
    readonly property bool hotCabin: !isNaN(insideTemp) && !stale && !climateOn
        && insideTemp >= hotThreshold
    readonly property var warnings: {
        let w = openings.map(o => i18n("%1 open", o.label))
        if (hasData && bodyKnown && !locked && !userPresent) w.push(i18n("Unlocked with nobody inside"))
        for (const t of ["front_left", "front_right", "rear_left", "rear_right"]) {
            const p = num("sensor", "tire_pressure_" + t)
            const u = unit("sensor", "tire_pressure_" + t)
            const flagged = isOn("binary_sensor", "tire_pressure_warning_" + t)
            if (flagged || (!isNaN(p) && ((u === "psi" && p < 36) || (u === "bar" && p < 2.5) || (u === "kPa" && p < 250))))
                w.push(i18n("Low tire pressure (%1)", t.replace("_", " ")))
        }
        if (hotCabin) w.push(i18n("Cabin is %1", Math.round(insideTemp) + tempUnit))
        return w
    }

    // ---------- plasmoid presentation ----------
    Plasmoid.icon: "car"
    // On the desktop: no frame, just a drop shadow behind the text. Still
    // switchable per instance in edit mode ("Show background").
    Plasmoid.backgroundHints: PlasmaCore.Types.ShadowBackground | PlasmaCore.Types.ConfigurableBackground
    Plasmoid.status: warnings.length > 0 ? PlasmaCore.Types.NeedsAttentionStatus : PlasmaCore.Types.ActiveStatus
    toolTipMainText: carName
    toolTipSubText: {
        if (connState === "setup" || connState === "notoken") return i18n("Not set up yet: open the widget's settings")
        if (!hasData) return connState === "error" ? lastError : i18n("Connecting to %1…", sourceName)
        let parts = [Math.round(battery) + "%"]
        if (!isNaN(range)) parts.push(fmtRange)
        if (statusLine) parts.push(statusLine)
        let s = parts.join(" · ")
        if (stale) s += "\n" + i18n("Asleep · data from %1 ago", ago(dataAsOf))
        return s + (warnings.length ? "\n⚠ " + warnings.join(", ") : "")
    }
    switchWidth: Kirigami.Units.gridUnit * 14
    switchHeight: Kirigami.Units.gridUnit * 14

    compactRepresentation: CompactView {}
    fullRepresentation: FullView {}

    onExpandedChanged: if (root.expanded) { loadHistory(); if (!isHA) rest.refreshSoon() }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Reconnect")
            icon.name: "view-refresh"
            onTriggered: root.reconnect()
        },
        PlasmaCore.Action {
            text: i18n("Open in Home Assistant")
            icon.name: "internet-services"
            visible: root.isHA && root.haUrl !== ""
            onTriggered: Qt.openUrlExternally(root.haUrl)
        },
        PlasmaCore.Action {
            // Cloud sources don't know where home is; HA uses its own home zone.
            text: i18n("Set home to the car's current location")
            icon.name: "go-home"
            visible: !root.isHA && !isNaN(root.lat)
            onTriggered: {
                Plasmoid.configuration.homeLat = String(root.lat)
                Plasmoid.configuration.homeLon = String(root.lon)
            }
        }
    ]

    // ---------- shell helper (secret, notifications, network fetches) ----------
    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        property var handlers: ({})
        property int seq: 0
        onNewData: (source, data) => {
            const h = handlers[source]
            delete handlers[source]
            disconnectSource(source)
            if (h) h(data["exit code"], (data["stdout"] || "").trim(), data["stderr"] || "")
        }
        function run(cmd, cb) {
            const c = cmd + " #" + (seq++)      // unique source name per call
            handlers[c] = cb
            connectSource(c)
        }
    }
    function shq(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }
    // Tokens live in the Secret Service keyring (KWallet / GNOME Keyring), one per
    // source: service=<secretService> backend=<ha|tessie|teslemetry>. Tokens saved
    // before there were several sources have no backend attribute; HA falls back to those.
    function loadToken() {
        connState = "init"
        exec.run("printf %s \"$HOME\"", (code, out) => { root.homeDir = out })
        if (isHA && !haUrl) {
            connState = "setup"
            lastError = i18n("Set your Home Assistant URL in the widget settings")
            return
        }
        if (backend === "demo") { token = "demo"; connect(); return }      // made-up car, no account
        const svc = shq(Plasmoid.configuration.secretService || "plasma-tesla-ha")
        let cmd = "secret-tool lookup service " + svc + " backend " + shq(backend)
        if (isHA) cmd += " || secret-tool lookup service " + svc
        exec.run(cmd, (code, out) => {
            if (code === 0 && out.length > 20) {
                token = out
                connect()
            } else {
                token = ""
                connState = "notoken"
                lastError = i18n("No %1 token saved yet: add it in the widget settings", sourceName)
            }
        })
    }
    // actions: [[key, label], ...]; cb(key) runs if the user clicks one.
    function notify(title, body, icon, actions, cb) {
        let cmd = "notify-send -a " + shq(carName) + " -i " + shq(icon || "car")
        if (actions && actions.length) {
            for (const a of actions) cmd += " -A " + shq(a[0] + "=" + a[1])
            cmd += " -u critical"
        }
        cmd += " " + shq(title) + " " + shq(body)
        exec.run(cmd, (code, out) => { if (cb && out) cb(out) })
    }

    // ---------- reverse geocoding (OpenStreetMap Nominatim, throttled) ----------
    property real geoLat: NaN
    property real geoLon: NaN
    Timer {
        id: geoTimer
        interval: 4000
        onTriggered: {
            if (isNaN(root.lat) || root.atHome) return
            if (!isNaN(root.geoLat) && Math.abs(root.geoLat - root.lat) < 0.0015 && Math.abs(root.geoLon - root.lon) < 0.0015) return
            root.geoLat = root.lat; root.geoLon = root.lon
            const url = "https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=17&lat=" + root.lat + "&lon=" + root.lon
            exec.run("curl -s -m 10 -A 'plasma-tesla-ha/2.0 (KDE Plasma widget)' " + root.shq(url), (code, out) => {
                try {
                    const d = JSON.parse(out), a = d.address || {}
                    const place = d.name && d.name !== a.road ? d.name : ""
                    const street = a.road || a.pedestrian || a.neighbourhood || ""
                    const town = a.city || a.town || a.village || a.suburb || ""
                    root.streetName = place || [street, town].filter(x => x).join(", ")
                } catch (e) { root.streetName = "" }
            })
        }
    }
    onLatChanged: { geoTimer.restart(); mapTimer.restart() }
    onLonChanged: { geoTimer.restart(); mapTimer.restart() }

    // ---------- car render (Tesla configurator image, cached on disk) ----------
    property string carImage: ""
    function fetchCarImage() {
        const c = Plasmoid.configuration
        if (!cacheDir || !c.useRender || !c.paintCode) { carImage = ""; return }
        const codes = [c.trimCode, c.paintCode, c.wheelCode, c.interiorCode].filter(x => x)
        const model = c.carModel || "my"
        const file = cacheDir + "/render_" + model + "_" + codes.join("_") + ".png"
        const url = "https://static-assets.tesla.com/configurator/compositor?context=design_studio_2&options="
            + codes.map(x => "$" + x).join(",") + "&view=STUD_3QTR&model=" + model + "&size=1440&bkba_opt=1"
        exec.run("mkdir -p " + shq(cacheDir) + " && { [ -s " + shq(file) + " ] || { curl -sfL -m 20 -A 'Mozilla/5.0 (plasma-tesla-ha)' -o "
                 + shq(file + ".part") + " " + shq(url) + " && mv " + shq(file + ".part") + " " + shq(file) + "; }; }",
                 (code) => { carImage = code === 0 ? "file://" + file : "" })
    }

    // ---------- map tiles (3x3 around the car, cached on disk) ----------
    readonly property int mapZoom: 15
    property var mapTiles: null            // {z, cx, cy, fx, fy, style, dir}
    readonly property bool darkTheme: Kirigami.Theme.backgroundColor.hslLightness < 0.5
    Timer {
        id: mapTimer
        interval: 1500
        onTriggered: root.fetchMap()
    }
    onCacheDirChanged: { mapTimer.restart(); fetchCarImage() }
    function fetchMap() {
        if (isNaN(lat) || !cacheDir || !Plasmoid.configuration.showMap) return
        const z = mapZoom, n = Math.pow(2, z), r = lat * Math.PI / 180
        const fx = (lon + 180) / 360 * n
        const fy = (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2 * n
        const cx = Math.floor(fx), cy = Math.floor(fy)
        const style = "osm"
        const script = Qt.resolvedUrl("../code/tiles.sh").toString().replace(/^file:\/\//, "")
        exec.run("sh " + shq(script) + " " + shq(cacheDir + "/tiles") + " " + style + " " + z + " " + cx + " " + cy, (code, out) => {
            if (code === 0) mapTiles = { z: z, cx: cx, cy: cy, fx: fx, fy: fy, style: style, dir: cacheDir + "/tiles" }
        })
    }

    // ---------- Home Assistant websocket ----------
    WebSocket {
        id: ws
        active: false
        url: root.wsUrl
        onTextMessageReceived: message => root.onMessage(JSON.parse(message))
        onStatusChanged: () => {
            if (ws.status === WebSocket.Error) {
                root.failPending(i18n("Connection to Home Assistant lost"))
                root.lastError = ws.errorString
                root.connState = "error"
                retry.restart()
            } else if (ws.status === WebSocket.Closed && root.connState !== "init") {
                root.failPending(i18n("Connection to Home Assistant lost"))
                if (root.connState !== "error") root.connState = "error"
                retry.restart()
            }
        }
    }
    // Closing a socket on purpose (reconnect) also reports Closed and starts this
    // timer; only act if the connection really isn't up by then. While Home
    // Assistant stays unreachable the wait doubles, 15 s up to 5 min; a working
    // connection (subscribe) sets it back.
    Timer {
        id: retry; interval: 15000
        onTriggered: {
            if (ws.status === WebSocket.Open || ws.status === WebSocket.Connecting) return
            interval = Math.min(interval * 2, 300000)
            root.connect()
        }
    }
    // Requests to Home Assistant that give up when no answer comes (see send).
    Timer {
        interval: 5000; running: root.isHA; repeat: true
        onTriggered: {
            const t = Date.now()
            for (const id in root.pendingDeadline) {
                if (root.pendingDeadline[id] > t) continue
                const cb = root.pending[id]
                delete root.pending[id]
                delete root.pendingDeadline[id]
                if (cb) cb(false, { message: i18n("No answer from Home Assistant") })
            }
        }
    }
    // Clock tick. A big jump between ticks means the computer was asleep: the
    // websocket may be dead without either side knowing, so start over.
    property real lastTick: Date.now() / 1000
    Timer {
        interval: 30000; running: true; repeat: true
        onTriggered: {
            const t = Date.now() / 1000
            const slept = t - root.lastTick > 90
            root.lastTick = t
            root.now = t
            if (slept) root.onWake()
        }
    }
    function onWake() {
        if (isHA) { if (connState !== "setup" && connState !== "notoken") resume() }
        else rest.refreshSoon()
    }
    // Reconnect with the same token, keeping what's on screen until fresh data arrives.
    function resume() { if (token) connect(); else loadToken() }
    // Keepalive: HA answers every ping with a pong. No message for 2.5 minutes
    // (network change, router restart...) means the connection is gone.
    property real lastMsgAt: 0
    Timer {
        interval: 60000; running: root.isHA && root.connState === "live"; repeat: true
        onTriggered: {
            if (root.lastMsgAt && Date.now() / 1000 - root.lastMsgAt > 150) { root.lastError = i18n("Connection lost; reconnecting"); root.resume(); return }
            root.send({ type: "ping" }, null)
        }
    }

    function connect() {
        if (!token) { loadToken(); return }
        failPending(i18n("Reconnecting to Home Assistant"))
        connState = "connecting"
        lastMsgAt = 0
        if (isHA) {
            ws.active = false
            ws.active = true
        } else {
            rest.start()
        }
    }
    function reconnect() {
        ws.active = false
        failPending(i18n("Settings changed"))
        retry.interval = 15000
        rest.stop()
        st = ({}); lastKnown = ({}); detectedPrefix = ""
        schedules.clear()
        rev++
        loadToken()
    }
    // timeoutMs: the callback gets a failure if no answer has come by then.
    function send(obj, cb, timeoutMs) {
        if (ws.status !== WebSocket.Open) { if (cb) cb(false, null); return -1 }
        if (obj.type !== "auth") {
            obj.id = msgId++
            if (cb) pending[obj.id] = cb
            if (cb && timeoutMs) pendingDeadline[obj.id] = Date.now() + timeoutMs
        }
        ws.sendTextMessage(JSON.stringify(obj))
        return obj.id
    }
    // Answer every request still waiting with a failure, so nothing (a busy
    // button, say) waits forever on a reply that won't come.
    property var pendingDeadline: ({})      // id -> ms since epoch
    function failPending(why) {
        const waiting = pending
        pending = ({})
        pendingDeadline = ({})
        for (const id in waiting) waiting[id](false, { message: why })
    }
    function onMessage(m) {
        lastMsgAt = Date.now() / 1000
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
            // Keep current values on screen; the subscription's first event
            // replaces them all. (reconnect() clears them when settings change.)
            if (prefix) subscribe()
            else detectVehicle()
            break
        case "event":
            if (m.id === subId) applyEvent(m.event)
            break
        case "result":
            if (pending[m.id]) {
                const cb = pending[m.id]
                delete pending[m.id]
                delete pendingDeadline[m.id]
                cb(m.success, m.success ? m.result : m.error)
            }
            else if (!m.success && m.error) lastError = m.error.message || ""
            break
        }
    }
    function subscribe() {
        retry.interval = 15000
        subId = send({ type: "subscribe_entities", entity_ids: watchedIds() }, null)
        connState = "live"
        lastError = ""
        loadHistory()
        loadLastKnown()
    }
    // No prefix configured: find the car among HA's entities. A Tesla is the
    // device that has both <prefix>_battery_level and a charge limit / charge cable.
    function detectVehicle() {
        send({ type: "get_states" }, (success, res) => {
            if (!success || !res) { connState = "error"; lastError = i18n("Couldn't read entities from Home Assistant"); return }
            const ids = {}
            for (const e of res) ids[e.entity_id] = true
            let found = ""
            for (const e of res) {
                const m = /^sensor\.(.+)_battery_level$/.exec(e.entity_id)
                if (m && (ids["number." + m[1] + "_charge_limit"] || ids["binary_sensor." + m[1] + "_charge_cable"])) { found = m[1]; break }
            }
            if (!found) {
                connState = "error"
                lastError = i18n("No Tesla found in Home Assistant. Is the Tesla Fleet, Teslemetry or Tessie integration set up?")
                return
            }
            detectedPrefix = found
            subscribe()
        })
    }
    // Cloud sources deliver a full snapshot each poll.
    function applySnapshot(map, asOf) {
        const t = asOf || Date.now() / 1000
        let next = ({})
        for (const id in map) {
            const old = st[id], s = String(map[id].s)
            next[id] = { s: s, a: map[id].a || {}, lc: old && old.s === s ? old.lc : t, lu: t }
        }
        st = next
        rev++
        checkNotifications()
        recordHistory()
    }
    property Schedules schedules: Schedules { host: root; rest: rest }
    RestBackend {
        id: rest
        service: root.isHA ? "" : root.backend
        token: root.isHA ? "" : root.token
        vin: (Plasmoid.configuration.vehicleId || "").trim()
        homeLat: parseFloat(Plasmoid.configuration.homeLat)
        homeLon: parseFloat(Plasmoid.configuration.homeLon)
        fast: root.expanded
        demoAsleep: !!Plasmoid.configuration.demoAsleep
        onConnected: if (root.connState !== "live") { root.connState = "live"; root.lastError = ""; root.loadHistory() }
        onSnapshot: (entities, asOf) => root.applySnapshot(entities, asOf)
        onFailed: (message, fatal) => {
            root.lastError = message
            if (fatal || !root.hasData) root.connState = "error"
        }
    }

    // ---------- local history (cloud sources: the widget records its own) ----------
    property var localHist: []             // [{t, b, c}] oldest first
    readonly property string histFile: cacheDir ? cacheDir + "/history-" + backend + ".jsonl" : ""
    function readLocalHistory() {
        if (isHA || !histFile) return
        if (backend === "demo") { localHist = Demo.history(Date.now() / 1000); loadHistory(); return }
        // Keep a year of records: rewrite the file without older ones, then read it.
        const cutoff = Math.round(Date.now() / 1000 - 365 * 86400)
        const prune = "[ -s " + shq(histFile) + " ] && awk -F'\"t\":' '{ split($2, a, \",\"); if (a[1] + 0 >= " + cutoff + ") print }' "
            + shq(histFile) + " > " + shq(histFile + ".tmp") + " && mv " + shq(histFile + ".tmp") + " " + shq(histFile) + "; "
        exec.run(prune + "tail -n 50000 " + shq(histFile) + " 2>/dev/null", (code, out) => {
            let h = []
            for (const line of out.split("\n")) { try { const r = JSON.parse(line); if (r && r.t) h.push(r) } catch (e) {} }
            localHist = h.concat(localHist)
            loadHistory()
        })
    }
    onHistFileChanged: { localHist = []; readLocalHistory() }
    function recordHistory() {
        if (isHA || backend === "demo" || !histFile || isNaN(battery)) return
        const t = Math.round(Date.now() / 1000), last = localHist.length ? localHist[localHist.length - 1] : null
        if (last && last.b === battery && last.c === chargingState && t - last.t < 900) return
        const rec = { t: t, b: battery, c: chargingState }
        localHist.push(rec)
        exec.run("mkdir -p " + shq(cacheDir) + " && printf '%s\\n' " + shq(JSON.stringify(rec)) + " >> " + shq(histFile), null)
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

    // ---------- last known values (fallback while entities are unknown) ----------
    function loadLastKnown() {
        const start = new Date(Date.now() - 14 * 86400000).toISOString()
        // Moment-to-moment values (speed, ETA, charger power…) must never be
        // shown from the past, so they get no fallback.
        const liveOnly = /_(speed|power|shift_state|time_to_arrival|time_to_full_charge|distance_to_arrival|destination|state_of_charge_at_arrival|traffic_delay|charger_power|charger_current|charger_voltage|charge_rate|fast_charger_type|preconditioning|user_present)$/
        const ids = watchedIds().filter(id => id !== "zone.home" && !liveOnly.test(id))
        // Entities whose useful data lives in attributes need the full history.
        const withAttrs = ids.filter(id => /^(device_tracker|climate|select|update|number)\./.test(id))
        const plain = ids.filter(id => withAttrs.indexOf(id) < 0)
        const handle = (success, res) => {
            if (!success || !res) return
            let lk = Object.assign({}, lastKnown)
            for (const id in res) {
                const arr = res[id]
                let best = null
                for (let i = 0; i < arr.length; i++) {
                    if (!ok(String(arr[i].s))) continue
                    const t = arr[i].lu || arr[i].lc
                    // since = start of the run of this value, skipping unknown gaps
                    // (a reload re-records the same value; that isn't new data)
                    const since = best && best.s === arr[i].s ? best.since : t
                    best = { s: arr[i].s, a: arr[i].a || {}, t: t, since: since }
                }
                if (best) lk[id] = best
            }
            lastKnown = lk
            rev++
        }
        send({ type: "history/history_during_period", start_time: start, entity_ids: withAttrs,
               minimal_response: false, no_attributes: false, significant_changes_only: false }, handle)
        send({ type: "history/history_during_period", start_time: start, entity_ids: plain,
               minimal_response: true, no_attributes: true, significant_changes_only: false }, handle)
    }

    // ---------- history (battery graph) ----------
    property var history: ({ battery: [], charging: [], from: 0, to: 0 })
    property int historyHours: 24
    property bool historyLoading: false
    function loadHistory(hours) {
        if (hours) historyHours = hours
        if (!isHA) { loadLocalHistory(); return }
        if (connState !== "live") return
        historyLoading = true
        const to = Date.now() / 1000, from = to - historyHours * 3600
        send({
            type: "history/history_during_period",
            start_time: new Date(from * 1000).toISOString(),
            entity_ids: [eid("sensor", "battery_level"), eid("sensor", "charging")],
            minimal_response: true, no_attributes: true, significant_changes_only: false
        }, (success, res) => {
            historyLoading = false
            if (!success || !res) return
            const pts = (res[eid("sensor", "battery_level")] || [])
                .map(p => ({ t: Math.max(p.lu || p.lc, from), v: Number(p.s) })).filter(p => !isNaN(p.v))
            let spans = [], startT = null
            for (const p of (res[eid("sensor", "charging")] || [])) {
                const t = Math.max(p.lu || p.lc, from)
                const on = p.s === "charging" || p.s === "starting"
                if (on && startT === null) startT = t
                else if (!on && startT !== null) { spans.push([startT, t]); startT = null }
            }
            if (startT !== null) spans.push([startT, to])
            history = { battery: pts, charging: spans, from: from, to: to }
        })
    }
    function loadLocalHistory() {
        const to = Date.now() / 1000, from = to - historyHours * 3600
        let i = localHist.length
        while (i > 0 && localHist[i - 1].t >= from) i--
        const recs = localHist.slice(Math.max(0, i - 1))   // include the value in force at `from`
        const pts = recs.filter(r => typeof r.b === "number").map(r => ({ t: Math.max(r.t, from), v: r.b }))
        let spans = [], startT = null
        for (const r of recs) {
            const t = Math.max(r.t, from), on = r.c === "charging" || r.c === "starting"
            if (on && startT === null) startT = t
            else if (!on && startT !== null) { spans.push([startT, t]); startT = null }
        }
        if (startT !== null) spans.push([startT, to])
        history = { battery: pts, charging: spans, from: from, to: to }
    }
    Timer { interval: 600000; running: root.connState === "live"; repeat: true; onTriggered: root.loadHistory() }

    // ---------- actions ----------
    // Labels of actions still running. Replaced, never changed in place, so
    // bindings that call isBusy update.
    property var busy: ({})
    function isBusy(label) { return !!busy[label] }
    function setBusy(label, on) {
        const b = Object.assign({}, busy)
        if (on) b[label] = true; else delete b[label]
        busy = b
    }
    function callService(domain, service, entity, data, label) {
        label = label || service
        setBusy(label, true)
        if (!isHA) {
            const key = entity.slice((domain + "." + prefix + "_").length)
            rest.command(domain, service, key, data, (success, message) => {
                setBusy(label, false)
                if (!success) notify(i18n("Command failed"), message || service, "dialog-error")
            })
            return
        }
        const msg = { type: "call_service", domain: domain, service: service, target: { entity_id: entity } }
        if (data) msg.service_data = data
        send(msg, (success, err) => {
            setBusy(label, false)
            if (!success) notify(i18n("Command failed"), err && err.message ? err.message : service, "dialog-error")
        }, 30000)
    }
    function toggleLock() { callService("lock", locked ? "unlock" : "lock", eid("lock", "lock"), null, "lock") }
    function toggleClimate() { callService("climate", climateOn ? "turn_off" : "turn_on", eid("climate", "climate"), null, "climate") }
    function climateOnNow() { callService("climate", "turn_on", eid("climate", "climate"), null, "climate") }
    function setPreset(p) { callService("climate", "set_preset_mode", eid("climate", "climate"), { preset_mode: p }, "climate") }
    function setTemp(t) {
        const lo = attr("climate", "climate", "min_temp") || 59, hi = attr("climate", "climate", "max_temp") || 82.5
        callService("climate", "set_temperature", eid("climate", "climate"), { temperature: Math.max(lo, Math.min(hi, t)) }, "temp")
    }
    // Heaters are usually selects (off/low/medium/high). HA's Tessie integration
    // has the steering wheel heater as an on/off switch instead.
    function heaterLevel(key) {
        if (has("select", key)) return sv("select", key)
        if (has("switch", key)) return sv("switch", key)
        return ""
    }
    function cycleSelect(key) {
        if (!has("select", key) && has("switch", key)) {
            callService("switch", isOn("switch", key) ? "turn_off" : "turn_on", eid("switch", key), null, key)
            return
        }
        const opts = attr("select", key, "options") || ["off", "low", "medium", "high"]
        const i = opts.indexOf(sv("select", key))
        callService("select", "select_option", eid("select", key), { option: opts[(i + 1) % opts.length] }, key)
    }
    function toggleDefrost() { callService("switch", isOn("switch", "defrost") ? "turn_off" : "turn_on", eid("switch", "defrost"), null, "defrost") }
    function toggleSentry() { callService("switch", sentry ? "turn_off" : "turn_on", eid("switch", "sentry_mode"), null, "sentry") }
    function flashLights() { callService("button", "press", eid("button", "flash_lights"), null, "flash") }
    function wake() { callService("button", "press", eid("button", "wake"), null, "wake") }
    function homelink() { callService("button", "press", eid("button", "homelink"), null, "homelink") }
    function toggleChargePort() {
        callService("cover", sv("cover", "charge_port_door") === "open" ? "close_cover" : "open_cover", eid("cover", "charge_port_door"), null, "port")
    }
    function toggleCharging() { callService("switch", charging ? "turn_off" : "turn_on", eid("switch", "charge"), null, "charge") }
    function setChargeLimit(v) { callService("number", "set_value", eid("number", "charge_limit"), { value: v }, "limit") }

    // ---------- notifications ----------
    property string prevCharging: ""
    property real openSince: 0
    property bool openNotified: false
    property bool hotNotified: false
    function checkNotifications() {
        if (!hasData) return
        const cs = chargingState
        if (Plasmoid.configuration.notifyChargeDone && prevCharging === "charging" && cs !== "charging" && ok(cs)) {
            const kwh = energyAdded
            const cost = costApplies && !isNaN(costOf(kwh)) ? " · ≈ " + money(costOf(kwh)) : ""
            const added = isNaN(kwh) ? "" : "\n" + i18n("Added %1 kWh", kwh.toFixed(1)) + cost
            if (cs === "complete")
                notify(i18n("Charging complete"), i18n("%1 is at %2% (%3)", carName, Math.round(battery), fmtRange) + added, "battery-full-charging")
            else if (battery < chargeLimit - 1)
                notify(i18n("Charging stopped"), i18n("%1 stopped at %2% — limit is %3%", carName, Math.round(battery), Math.round(chargeLimit)) + added, "battery-caution")
        }
        if (ok(cs)) prevCharging = cs

        const bad = !atHome && !userPresent && (openings.length > 0 || (ok(sv("lock", "lock")) && !locked))
        if (bad) {
            if (!openSince) openSince = Date.now() / 1000
        } else {
            openSince = 0
            openNotified = false
        }

        if (hotCabin && Plasmoid.configuration.notifyHotCabin && !hotNotified) {
            hotNotified = true
            notify(i18n("%1 is hot inside", carName),
                   i18n("Cabin is %1 and climate is off.", Math.round(insideTemp) + tempUnit),
                   "temperature-high", [["cool", i18n("Cool it down")]],
                   key => { if (key === "cool") root.climateOnNow() })
        } else if (!isNaN(insideTemp) && (climateOn || insideTemp < hotThreshold - (tempUnit === "°C" ? 3 : 5))) {
            hotNotified = false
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
    Connections {
        target: Plasmoid.configuration
        function onSecretServiceChanged() { root.reconnect() }
        function onBackendChanged() { root.reconnect() }
        function onVehiclePrefixChanged() { root.reconnect() }
        function onVehicleIdChanged() { root.reconnect() }
        function onTokenRevChanged() { root.reconnect() }
        function onCarModelChanged() { root.fetchCarImage() }
        function onInteriorCodeChanged() { root.fetchCarImage() }
        function onShowMapChanged() { mapTimer.restart() }
        function onUseRenderChanged() { root.fetchCarImage() }
        function onPaintCodeChanged() { root.fetchCarImage() }
        function onTrimCodeChanged() { root.fetchCarImage() }
        function onWheelCodeChanged() { root.fetchCarImage() }
    }

    Component.onCompleted: loadToken()
}
