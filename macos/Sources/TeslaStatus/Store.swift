import AppKit
import CoreLocation
import Foundation
import Observation

struct HistoryPoint { var t: Double; var v: Double }
struct Span { var start: Double; var end: Double }
struct HistorySeries {
    var battery: [HistoryPoint] = []
    var charging: [Span] = []
    var from: Double = 0
    var to: Double = 0
}

/// Everything about the car and the connection. Port of the Plasma widget's
/// main.qml: entities are kept in Home Assistant's shape whatever the source.
@MainActor @Observable
final class Store {
    // ---------- settings (copied from UserDefaults; see readPrefs) ----------
    var backend = "ha"
    var haUrl = ""
    var prefPrefix = ""
    var vehicleId = ""
    var rate = 0.15
    var hotThresholdF = 105.0
    var homelinkRadius = 300.0
    var confirmUnlock = true
    var showRange = false
    var showMap = true
    var paintColor = "#5f6266"

    // ---------- connection ----------
    var token = ""
    var connState = "init"      // init | setup | notoken | connecting | auth | live | error
    var lastError = ""
    var detectedPrefix = ""

    // ---------- entities ----------
    var st: [String: Entity] = [:]
    var lastKnown: [String: LastKnown] = [:]
    var now = Date().timeIntervalSince1970

    // ---------- UI state ----------
    var busy: Set<String> = []  // labels of actions still running
    var armed = ""              // two-step confirmation (unlock, frunk, trunk, garage, wake)
    var actionError = ""
    var popoverOpen = false { didSet { cloud.fast = popoverOpen; if popoverOpen { onOpen() } } }
    var streetName = ""
    var carImage: NSImage?
    var history = HistorySeries()
    var historyHours = 24
    var historyLoading = false

    @ObservationIgnored var schedules: Schedules!
    @ObservationIgnored let ha: HAClient
    @ObservationIgnored let cloud: CloudBackend
    @ObservationIgnored private var msgId = 1
    @ObservationIgnored private var subId = -1
    @ObservationIgnored private var pending: [Int: (Bool, Any?) -> Void] = [:]
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retryDelay = Store.firstRetryDelay
    @ObservationIgnored private var prefsTask: Task<Void, Never>?
    @ObservationIgnored private var disarmTask: Task<Void, Never>?
    @ObservationIgnored private var errorTask: Task<Void, Never>?
    @ObservationIgnored private var lastMsgAt = 0.0
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var connSig = ""
    @ObservationIgnored private var imageSig = ""
    @ObservationIgnored private var localHist: [HistRec] = []
    @ObservationIgnored private var geoLat = Double.nan
    @ObservationIgnored private var geoLon = Double.nan
    @ObservationIgnored private var prevCharging = ""
    @ObservationIgnored private var openSince = 0.0
    @ObservationIgnored private var openNotified = false
    @ObservationIgnored private var hotNotified = false

    init() {
        Pref.register()
        ha = HAClient()
        cloud = CloudBackend()
        schedules = Schedules(store: self)
        readPrefs()
        connSig = connectionSignature()
        imageSig = imageSignature()

        ha.onMessage = { [weak self] m in self?.onMessage(m) }
        ha.onClosed = { [weak self] msg in self?.onSocketClosed(msg) }
        cloud.onSnapshot = { [weak self] e, t in self?.applySnapshot(e, t) }
        cloud.onConnected = { [weak self] in
            guard let self, self.connState != "live" else { return }
            self.connState = "live"
            self.lastError = ""
            self.loadHistory()
        }
        cloud.onFailed = { [weak self] msg, fatal in
            guard let self else { return }
            self.lastError = msg
            if fatal || !self.hasData { self.connState = "error" }
        }
        Notifier.shared.onAction = { [weak self] id in if id == "cool" { self?.climateOnNow() } }

        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                Store.applyAppearance()
                self?.prefsChanged()
            }
        }
        // Not now: the Store is made while the app itself is still starting.
        DispatchQueue.main.async { Store.applyAppearance() }
        // The Mac slept: the websocket may be dead without either side knowing.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onWake() }
        }
        Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self else { return }
                self.tick()
            }
        }
        fetchCarImage()
        readLocalHistory()
        loadToken()
    }

    // MARK: settings

    /// Light or dark for the whole app (panel and Settings window), or the Mac's own setting.
    static func applyAppearance() {
        let a: NSAppearance? = switch Pref.str("appearance") {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
        // NSApp, not NSApplication.shared: this also runs while the app is being created
        // (it registers defaults), when asking for the shared app would make a second one.
        guard let app = NSApp else { return }
        if app.appearance != a { app.appearance = a }
    }
    /// The sun/moon button: switch to the other one of light and dark from what's showing now.
    func toggleAppearance(showingDark: Bool) {
        Pref.d.set(showingDark ? "light" : "dark", forKey: "appearance")
        Store.applyAppearance()
    }

    private func readPrefs() {
        backend = Pref.backend
        haUrl = Pref.haUrl
        prefPrefix = Pref.str("vehiclePrefix")
        vehicleId = Pref.str("vehicleId")
        rate = Pref.double("electricityRate")
        hotThresholdF = Pref.double("hotCabinThreshold")
        homelinkRadius = Pref.double("homelinkRadius")
        confirmUnlock = Pref.bool("confirmUnlock")
        showRange = Pref.bool("menuShowRange")
        showMap = Pref.bool("showMap")
        paintColor = Pref.str("paintColor").isEmpty ? "#5f6266" : Pref.str("paintColor")
        cloud.homeLat = Pref.homeLat
        cloud.homeLon = Pref.homeLon
    }
    private func connectionSignature() -> String {
        [Pref.backend, Pref.haUrl, Pref.str("vehiclePrefix"), Pref.str("vehicleId"), String(Pref.d.integer(forKey: "tokenRev"))]
            .joined(separator: "|")
    }
    private func imageSignature() -> String {
        ["useRender", "carModel", "paintCode", "trimCode", "wheelCode", "interiorCode", "backend"]
            .map { Pref.d.object(forKey: $0).map { "\($0)" } ?? "" }.joined(separator: "|")
    }
    /// Text fields write on every keystroke, so wait for typing to pause.
    private func prefsChanged() {
        prefsTask?.cancel()
        prefsTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, !Task.isCancelled else { return }
            self.readPrefs()
            let c = self.connectionSignature()
            if c != self.connSig { self.connSig = c; self.reconnect() }
            let i = self.imageSignature()
            if i != self.imageSig { self.imageSig = i; self.fetchCarImage() }
        }
    }

    // MARK: entity helpers

    var isHA: Bool { backend == "ha" }
    var sourceName: String {
        switch backend {
        case "ha": return "Home Assistant"
        case "tessie": return "Tessie"
        case "demo": return "Demo"
        default: return "Teslemetry"
        }
    }
    var prefix: String { isHA ? (prefPrefix.isEmpty ? detectedPrefix : prefPrefix) : "car" }
    var wsUrl: String {
        var u = haUrl
        if u.hasPrefix("http") { u = "ws" + u.dropFirst(4) }
        return u + "/api/websocket"
    }

    /// The HA Tesla integrations (Tesla Fleet, Teslemetry, Tessie) name a few
    /// entities differently; fall back to the alternative name when it's the one present.
    static let aliases: [String: String] = [
        "cover.windows": "vent_windows",
        "binary_sensor.preconditioning": "preconditioning_enabled",
        "switch.defrost": "defrost_mode",
        "select.seat_heater_front_left": "seat_heater_left",
        "select.seat_heater_front_right": "seat_heater_right",
    ]
    func eid(_ domain: String, _ key: String) -> String {
        let id = "\(domain).\(prefix)_\(key)"
        if let alt = Store.aliases["\(domain).\(key)"], st[id] == nil, lastKnown[id] == nil {
            let a = "\(domain).\(prefix)_\(alt)"
            if st[a] != nil || lastKnown[a] != nil { return a }
        }
        return id
    }
    /// Live state if it's real; otherwise the last real value HA recorded (after
    /// an HA restart, Tesla entities stay "unknown" until the car wakes).
    func cur(_ id: String) -> Entity? {
        let live = st[id]
        if let live, Store.ok(live.s) { return live }
        guard let lk = lastKnown[id] else { return live }
        var a = live?.a ?? [:]
        for (k, v) in lk.a { a[k] = v }
        return Entity(s: lk.s, a: a, lc: lk.since, lu: lk.t, fallback: true)
    }
    func ent(_ d: String, _ k: String) -> Entity? { cur(eid(d, k)) }
    func liveState(_ d: String, _ k: String) -> String { st[eid(d, k)]?.s ?? "" }
    func sv(_ d: String, _ k: String) -> String { ent(d, k)?.s ?? "" }
    static func ok(_ v: String) -> Bool { v != "" && v != "unknown" && v != "unavailable" }
    func ok(_ v: String) -> Bool { Store.ok(v) }
    func num(_ d: String, _ k: String) -> Double { let v = sv(d, k); return ok(v) ? (Double(v) ?? .nan) : .nan }
    func attr(_ d: String, _ k: String, _ name: String) -> Any? { ent(d, k)?.a[name] }
    func attrNum(_ d: String, _ k: String, _ name: String) -> Double { jnum(attr(d, k, name)) ?? .nan }
    func unit(_ d: String, _ k: String) -> String { jstr(attr(d, k, "unit_of_measurement")) ?? "" }
    func isOn(_ d: String, _ k: String) -> Bool { sv(d, k) == "on" }
    func has(_ d: String, _ k: String) -> Bool { ent(d, k) != nil }

    static let watched: [(String, [String])] = [
        ("binary_sensor", ["status", "charge_cable", "user_present", "preconditioning",
                           "front_driver_window", "front_passenger_window", "rear_driver_window", "rear_passenger_window",
                           "front_driver_door", "rear_driver_door", "front_passenger_door", "rear_passenger_door",
                           "tire_pressure_warning_front_left", "tire_pressure_warning_front_right",
                           "tire_pressure_warning_rear_left", "tire_pressure_warning_rear_right"]),
        ("climate", ["climate"]),
        ("cover", ["windows", "charge_port_door", "frunk", "trunk"]),
        ("device_tracker", ["location", "route"]),
        ("lock", ["lock", "charge_cable_lock"]),
        ("number", ["charge_limit", "charge_current"]),
        ("sensor", ["charging", "battery_level", "charge_energy_added", "charger_power",
                    "charger_voltage", "charger_current", "charge_rate", "battery_range",
                    "inside_temperature", "outside_temperature", "distance_to_arrival", "time_to_full_charge",
                    "time_to_arrival", "shift_state", "speed", "power", "odometer", "destination",
                    "state_of_charge_at_arrival", "traffic_delay", "fast_charger_type", "driver_temperature_setting",
                    "tire_pressure_front_left", "tire_pressure_front_right", "tire_pressure_rear_left", "tire_pressure_rear_right"]),
        ("switch", ["sentry_mode", "defrost", "charge", "steering_wheel_heater"]),
        ("select", ["seat_heater_front_left", "seat_heater_front_right", "steering_wheel_heater"]),
        ("update", ["update"]),
        ("button", ["flash_lights", "honk_horn", "wake", "homelink"]),
    ]
    func watchedIds() -> [String] {
        var out = ["zone.home"]
        for (d, keys) in Store.watched {
            for k in keys {
                out.append("\(d).\(prefix)_\(k)")
                if let alt = Store.aliases["\(d).\(k)"] { out.append("\(d).\(prefix)_\(alt)") }
            }
        }
        return out
    }

    // MARK: derived vehicle model

    var carName: String {
        if let f = jstr(attr("sensor", "battery_level", "friendly_name")) {
            return f.replacingOccurrences(of: #"\s*Battery level$"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        if isHA && !prefix.isEmpty { return cap(prefix.replacingOccurrences(of: "_", with: " ")) }
        return "Tesla"
    }
    var hasData: Bool { ent("sensor", "battery_level") != nil }
    var battery: Double { num("sensor", "battery_level") }
    var range: Double { num("sensor", "battery_range") }
    var rangeUnit: String { let u = unit("sensor", "battery_range"); return u.isEmpty ? "mi" : u }
    var fmtRange: String { range.isNaN ? "" : "\(Int(range.rounded())) \(rangeUnit)" }
    var chargeLimit: Double { num("number", "charge_limit") }
    var chargingState: String { sv("sensor", "charging") }
    var charging: Bool { chargingState == "charging" || chargingState == "starting" }
    var pluggedIn: Bool { isOn("binary_sensor", "charge_cable") || (ok(chargingState) && chargingState != "disconnected") }
    var fastCharger: String { sv("sensor", "fast_charger_type") }
    var fastCharging: Bool {
        charging && ok(fastCharger)
            && fastCharger.range(of: #"^(<invalid>|none|mcsingle|)$"#, options: [.regularExpression, .caseInsensitive]) == nil
    }
    var statusState: String { sv("binary_sensor", "status") }
    var awake: Bool { statusState == "on" }
    var asleep: Bool { statusState == "off" }
    /// Tesla only sends data while the car is awake, so while it sleeps every
    /// value is as old as the moment it fell asleep.
    var usingCache: Bool { ent("sensor", "battery_level")?.fallback ?? false }
    var dataAsOf: Double {
        if usingCache {
            if let z = lastKnown[eid("binary_sensor", "status")], z.s == "off" { return z.since }
            return ent("sensor", "battery_level")?.lu ?? 0
        }
        if asleep, let e = ent("binary_sensor", "status") { return e.lc }
        return 0
    }
    var stale: Bool { usingCache || (dataAsOf > 0 && now - dataAsOf > 1800) }
    var shift: String { sv("sensor", "shift_state").lowercased() }
    var driving: Bool { shift == "d" || shift == "r" || shift == "n" }
    var locked: Bool { sv("lock", "lock") == "locked" }
    var sentry: Bool { isOn("switch", "sentry_mode") }
    var climateState: String { sv("climate", "climate") }
    var climateOn: Bool { ok(climateState) && climateState != "off" }
    var climatePreset: String { jstr(attr("climate", "climate", "preset_mode")) ?? "off" }
    var targetTemp: Double { attrNum("climate", "climate", "temperature") }
    var insideTemp: Double { num("sensor", "inside_temperature") }
    var tempUnit: String { let u = unit("sensor", "inside_temperature"); return u.isEmpty ? "°F" : u }
    var userPresent: Bool { isOn("binary_sensor", "user_present") }

    // location
    var lat: Double { attrNum("device_tracker", "location", "latitude") }
    var lon: Double { attrNum("device_tracker", "location", "longitude") }
    var locationState: String { sv("device_tracker", "location") }
    var atHome: Bool { locationState == "home" }
    var home: (lat: Double, lon: Double)? {
        guard let z = st["zone.home"], let la = z.a.num("latitude"), let lo = z.a.num("longitude") else { return nil }
        return (la, lo)
    }
    var homeDistance: Double {
        guard let h = home, !lat.isNaN else { return .nan }
        return haversine(lat, lon, h.lat, h.lon)
    }
    var nearHome: Bool { !homeDistance.isNaN && homeDistance <= homelinkRadius }
    var locationLabel: String {
        if !ok(locationState) { return streetName }
        if locationState == "home" { return "Home" }
        if locationState != "not_home" { return cap(locationState) }
        return streetName.isEmpty ? "Away" : streetName
    }

    var activity: String {
        if !hasData { return "" }
        if driving { return "Driving" }
        if charging { return "Charging" }
        if chargingState == "complete" { return "Charge complete" }
        return "Parked"
    }
    var activitySince: Double {
        let e = charging || chargingState == "complete" ? ent("sensor", "charging") : ent("device_tracker", "location")
        return e?.lc ?? 0
    }
    func ago(_ ts: Double) -> String {
        if ts <= 0 { return "" }
        let s = max(0, now - ts)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86400 { return "\(Int(s / 3600))h" }
        return "\(Int(s / 86400))d"
    }
    func untilIso(_ iso: String) -> String {
        guard ok(iso), let d = ISO.parse(iso) else { return "" }
        let m = Int(((d.timeIntervalSince1970 - now) / 60).rounded())
        if m < 0 { return "" }
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
    var statusLine: String { [activity, locationLabel, ago(activitySince)].filter { !$0.isEmpty }.joined(separator: " · ") }

    // charging cost
    var energyAdded: Double { num("sensor", "charge_energy_added") }
    func costOf(_ kwh: Double) -> Double { kwh.isNaN || !(rate > 0) ? .nan : kwh * rate }
    func money(_ v: Double) -> String { v.isNaN ? "–" : v.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD")) }
    var currencySymbol: String { Locale.current.currencySymbol ?? "$" }
    /// The hot-cabin threshold is stored in °F; compare in the car's unit.
    var hotThreshold: Double { tempUnit == "°C" ? (hotThresholdF - 32) * 5 / 9 : hotThresholdF }
    /// The home rate only applies to charging at home, not Superchargers.
    var costApplies: Bool { !fastCharging && atHome }
    var sessionCost: Double { costApplies ? costOf(energyAdded) : .nan }

    // warnings
    /// After an HA restart the Tesla entities are "unknown" until the car next
    /// reports; ignore open/closed data until it's real.
    var bodyKnown: Bool { ok(liveState("lock", "lock")) }
    var openings: [(key: String, label: String)] {
        guard bodyKnown else { return [] }
        let names: [(String, String)] = [
            ("front_driver_door", "Driver door"), ("front_passenger_door", "Passenger door"),
            ("rear_driver_door", "Rear left door"), ("rear_passenger_door", "Rear right door"),
            ("front_driver_window", "Driver window"), ("front_passenger_window", "Passenger window"),
            ("rear_driver_window", "Rear left window"), ("rear_passenger_window", "Rear right window"),
        ]
        var out: [(key: String, label: String)] = []
        for (k, label) in names where isOn("binary_sensor", k) { out.append((k, label)) }
        if sv("cover", "frunk") == "open" { out.append(("frunk", "Frunk")) }
        if sv("cover", "trunk") == "open" { out.append(("trunk", "Trunk")) }
        if sv("cover", "charge_port_door") == "open" && !pluggedIn { out.append(("charge_port", "Charge port")) }
        return out
    }
    var hotCabin: Bool { !insideTemp.isNaN && !stale && !climateOn && insideTemp >= hotThreshold }
    var warnings: [String] {
        var w = openings.map { "\($0.label) open" }
        if hasData && bodyKnown && !locked && !userPresent { w.append("Unlocked with nobody inside") }
        for t in ["front_left", "front_right", "rear_left", "rear_right"] {
            let p = num("sensor", "tire_pressure_" + t)
            let u = unit("sensor", "tire_pressure_" + t)
            let flagged = isOn("binary_sensor", "tire_pressure_warning_" + t)
            let low = !p.isNaN && ((u == "psi" && p < 36) || (u == "bar" && p < 2.5) || (u == "kPa" && p < 250))
            if flagged || low { w.append("Low tire pressure (\(t.replacingOccurrences(of: "_", with: " ")))") }
        }
        if hotCabin { w.append("Cabin is \(Int(insideTemp.rounded()))\(tempUnit)") }
        return w
    }

    var lastUpdate: Double {
        let marker = ".\(prefix)_"
        return st.filter { $0.key.contains(marker) }.map { $0.value.lu }.max() ?? 0
    }

    // menu bar
    var menuTitle: String {
        guard hasData, !battery.isNaN else { return "" }
        return showRange && !range.isNaN ? fmtRange : "\(Int(battery.rounded()))%"
    }
    var menuIcon: String {
        if !warnings.isEmpty { return "exclamationmark.triangle.fill" }
        return charging ? "bolt.car.fill" : "car.fill"
    }

    // MARK: connection

    func loadToken() {
        connState = "init"
        if isHA && haUrl.isEmpty {
            connState = "setup"
            lastError = "Add your Home Assistant URL in Settings."
            return
        }
        if backend == "demo" { token = "demo"; connect(); return }
        if let t = Keychain.get(backend), t.count > 20 {
            token = t
            connect()
        } else {
            token = ""
            connState = "notoken"
            lastError = Keychain.lastError.isEmpty
                ? "No \(sourceName) token saved yet: add it in Settings."
                : "Couldn't read the \(sourceName) token from the keychain: \(Keychain.lastError)"
        }
    }

    func connect() {
        if token.isEmpty { loadToken(); return }
        failPending("Reconnecting to Home Assistant")
        connState = "connecting"
        lastMsgAt = 0
        if isHA {
            guard let url = URL(string: wsUrl), url.scheme == "wss", url.host != nil else {
                connState = "error"
                lastError = "That Home Assistant URL doesn't look right. It should start with https://"
                return
            }
            ha.open(url)
        } else {
            cloud.service = backend
            cloud.token = token
            cloud.vin = vehicleId
            cloud.fast = popoverOpen
            cloud.start()
        }
    }

    /// Settings changed: start over.
    func reconnect() {
        ha.close()
        failPending("Settings changed")
        retryDelay = Store.firstRetryDelay
        cloud.stop()
        retryTask?.cancel()
        st = [:]
        lastKnown = [:]
        detectedPrefix = ""
        history = HistorySeries()
        schedules.clear()
        localHist = []
        readLocalHistory()
        loadToken()
    }

    /// Reconnect with the same token, keeping what's on screen until fresh data arrives.
    func resume() { if token.isEmpty { loadToken() } else { connect() } }

    private func onWake() {
        if isHA { if connState != "setup" && connState != "notoken" { resume() } }
        else { cloud.refreshSoon() }
    }

    private func onOpen() {
        loadHistory()
        if !isHA { cloud.refreshSoon() }
        if isHA && connState == "error" { resume() }
    }

    private func onSocketClosed(_ msg: String) {
        failPending("Connection to Home Assistant lost")
        if connState == "setup" || connState == "notoken" { return }
        lastError = msg
        connState = "error"
        // Back off while Home Assistant stays unreachable: 15 s, 30 s, 1 min...
        // up to 5 min. Waking the Mac or opening the panel still retries at once.
        let delay = retryDelay
        retryDelay = Store.nextRetryDelay(after: delay)
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            if !self.ha.isOpen { self.connect() }
        }
    }

    nonisolated static let firstRetryDelay: Double = 15
    nonisolated static let maxRetryDelay: Double = 300
    nonisolated static func nextRetryDelay(after d: Double) -> Double { min(d * 2, maxRetryDelay) }

    /// Answer every request still waiting for Home Assistant with a failure, so
    /// nothing (a busy button, say) waits forever on a reply that won't come.
    private func failPending(_ why: String) {
        let waiting = pending
        pending = [:]
        for (_, cb) in waiting.sorted(by: { $0.key < $1.key }) { cb(false, ["message": why] as JSONObject) }
    }

    private func tick() {
        now = Date().timeIntervalSince1970
        ticks += 1
        // Keepalive: HA answers every ping. No message for 2.5 minutes means
        // the connection is gone (network change, router restart...).
        if isHA && connState == "live" && ticks % 2 == 0 {
            if lastMsgAt > 0 && now - lastMsgAt > 150 {
                lastError = "Connection lost; reconnecting"
                resume()
            } else {
                send(["type": "ping"])
            }
        }
        if ticks % 20 == 0 && connState == "live" { loadHistory() }
        if ticks % 2 == 0 { checkLeftOpen() }
    }

    /// Send a request to Home Assistant. With a timeout, the callback gets a
    /// failure if no reply has come by then.
    @discardableResult
    func send(_ obj: JSONObject, timeout: Double? = nil, _ cb: ((Bool, Any?) -> Void)? = nil) -> Int {
        guard ha.isOpen else { cb?(false, nil); return -1 }
        var o = obj
        let id = msgId
        msgId += 1
        o["id"] = id
        if let cb {
            pending[id] = cb
            if let timeout {
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    guard let self, let cb = self.pending.removeValue(forKey: id) else { return }
                    cb(false, ["message": "No answer from Home Assistant"] as JSONObject)
                }
            }
        }
        ha.send(o)
        return id
    }

    private func onMessage(_ m: JSONObject) {
        lastMsgAt = Date().timeIntervalSince1970
        switch m.str("type") ?? "" {
        case "auth_required":
            connState = "auth"
            ha.send(["type": "auth", "access_token": token])
        case "auth_invalid":
            connState = "error"
            lastError = "Home Assistant rejected the token"
            ha.close()
        case "auth_ok":
            // Keep what's on screen; the subscription's first event replaces it all.
            if prefix.isEmpty { detectVehicle() } else { subscribe() }
        case "event":
            if let id = m.num("id"), Int(id) == subId, let ev = m["event"] as? JSONObject { applyEvent(ev) }
        case "result":
            guard let idD = m.num("id") else { break }
            let success = m.bool("success") ?? false
            if let cb = pending.removeValue(forKey: Int(idD)) { cb(success, success ? m["result"] : m["error"]) }
        default:
            break
        }
    }

    private func subscribe() {
        retryDelay = Store.firstRetryDelay
        subId = send(["type": "subscribe_entities", "entity_ids": watchedIds()])
        connState = "live"
        lastError = ""
        loadHistory()
        loadLastKnown()
    }

    /// No prefix configured: find the car. A Tesla is the device that has both
    /// <prefix>_battery_level and a charge limit or charge cable entity.
    private func detectVehicle() {
        send(["type": "get_states"]) { [weak self] success, res in
            guard let self else { return }
            guard success, let list = res as? [JSONObject] else {
                self.connState = "error"
                self.lastError = "Couldn't read entities from Home Assistant"
                return
            }
            guard let found = Store.detectPrefix(Set(list.compactMap { $0.str("entity_id") })) else {
                self.connState = "error"
                self.lastError = "No Tesla found in Home Assistant. Is the Tesla Fleet, Teslemetry or Tessie integration set up?"
                return
            }
            self.detectedPrefix = found
            self.subscribe()
        }
    }

    /// The entity prefix of the first Tesla among these entity ids, if any.
    nonisolated static func detectPrefix(_ ids: Set<String>) -> String? {
        for id in ids.sorted() where id.hasPrefix("sensor.") && id.hasSuffix("_battery_level") {
            let p = String(id.dropFirst("sensor.".count).dropLast("_battery_level".count))
            if ids.contains("number.\(p)_charge_limit") || ids.contains("binary_sensor.\(p)_charge_cable") { return p }
        }
        return nil
    }

    /// Charging sessions from a time-ordered list of charging states. Times
    /// before `from` are clamped to it; a session still running ends at `to`.
    nonisolated static func chargingSpans(_ states: [(t: Double, s: String)], from: Double, to: Double) -> [Span] {
        var spans: [Span] = []
        var startT: Double?
        for (t0, s) in states {
            let t = max(t0, from), on = s == "charging" || s == "starting"
            if on && startT == nil { startT = t }
            else if !on, let st = startT { spans.append(Span(start: st, end: t)); startT = nil }
        }
        if let st = startT { spans.append(Span(start: st, end: to)) }
        return spans
    }

    /// The app's own history (cloud sources) as a graph for the window from...to.
    nonisolated static func series(_ hist: [HistRec], from: Double, to: Double) -> HistorySeries {
        var i = hist.count
        while i > 0 && hist[i - 1].t >= from { i -= 1 }
        let recs = hist[max(0, i - 1)...]       // include the value in force at `from`
        let pts = recs.map { HistoryPoint(t: max($0.t, from), v: $0.b) }
        let spans = chargingSpans(recs.map { ($0.t, $0.c) }, from: from, to: to)
        return HistorySeries(battery: pts, charging: spans, from: from, to: to)
    }

    /// Cloud sources deliver a full snapshot each poll.
    private func applySnapshot(_ map: [String: Val], _ asOf: Double) {
        var next: [String: Entity] = [:]
        for (id, v) in map {
            let old = st[id]
            next[id] = Entity(s: v.s, a: v.a, lc: old?.s == v.s ? old!.lc : asOf, lu: asOf)
        }
        st = next
        afterUpdate()
        recordHistory()
    }

    private func applyEvent(_ ev: JSONObject) {
        var s = st
        if let added = ev["a"] as? JSONObject {
            for (id, x) in added {
                guard let x = x as? JSONObject else { continue }
                let lc = x.num("lc") ?? 0
                s[id] = Entity(s: x.str("s") ?? "unknown", a: x["a"] as? JSONObject ?? [:], lc: lc, lu: x.num("lu") ?? lc)
            }
        }
        if let changed = ev["c"] as? JSONObject {
            for (id, ch) in changed {
                guard var e = s[id], let ch = ch as? JSONObject else { continue }
                if let p = ch["+"] as? JSONObject {
                    if let v = p.str("s") { e.s = v }
                    if let pa = p["a"] as? JSONObject { for (k, v) in pa { e.a[k] = v } }
                    if let lc = p.num("lc") { e.lc = lc; e.lu = lc }
                    if let lu = p.num("lu") { e.lu = lu }
                }
                if let r = ch["-"] as? JSONObject, let keys = r["a"] as? [String] {
                    for k in keys { e.a.removeValue(forKey: k) }
                }
                s[id] = e
            }
        }
        if let removed = ev["r"] as? [String] { for id in removed { s.removeValue(forKey: id) } }
        st = s
        afterUpdate()
    }

    private func afterUpdate() {
        checkNotifications()
        reverseGeocode()
    }

    // MARK: last known values (fallback while entities are unknown)

    private func loadLastKnown() {
        let start = ISO.string(Date().addingTimeInterval(-14 * 86400))
        // Moment-to-moment values must never be shown from the past.
        let liveOnly = #"_(speed|power|shift_state|time_to_arrival|time_to_full_charge|distance_to_arrival|destination|state_of_charge_at_arrival|traffic_delay|charger_power|charger_current|charger_voltage|charge_rate|fast_charger_type|preconditioning|user_present)$"#
        let ids = watchedIds().filter { $0 != "zone.home" && $0.range(of: liveOnly, options: .regularExpression) == nil }
        let withAttrs = ids.filter { $0.range(of: #"^(device_tracker|climate|select|update|number)\."#, options: .regularExpression) != nil }
        let plain = ids.filter { !withAttrs.contains($0) }
        let handle: (Bool, Any?) -> Void = { [weak self] success, res in
            guard let self, success, let res = res as? JSONObject else { return }
            var lk = self.lastKnown
            for (id, arr) in res {
                guard let arr = arr as? [JSONObject] else { continue }
                var best: LastKnown?
                for p in arr {
                    guard let s = p.str("s"), Store.ok(s) else { continue }
                    let t = p.num("lu") ?? p.num("lc") ?? 0
                    // since = start of this value's run, skipping unknown gaps
                    let since = best?.s == s ? best!.since : t
                    best = LastKnown(s: s, a: p["a"] as? JSONObject ?? [:], t: t, since: since)
                }
                if let best { lk[id] = best }
            }
            self.lastKnown = lk
        }
        send(["type": "history/history_during_period", "start_time": start, "entity_ids": withAttrs,
              "minimal_response": false, "no_attributes": false, "significant_changes_only": false], handle)
        send(["type": "history/history_during_period", "start_time": start, "entity_ids": plain,
              "minimal_response": true, "no_attributes": true, "significant_changes_only": false], handle)
    }

    // MARK: history (battery graph)

    func loadHistory(_ hours: Int? = nil) {
        if let hours { historyHours = hours }
        if !isHA { loadLocalHistory(); return }
        guard connState == "live" else { return }
        historyLoading = true
        let to = Date().timeIntervalSince1970, from = to - Double(historyHours) * 3600
        let bId = eid("sensor", "battery_level"), cId = eid("sensor", "charging")
        send(["type": "history/history_during_period",
              "start_time": ISO.string(Date(timeIntervalSince1970: from)),
              "entity_ids": [bId, cId],
              "minimal_response": true, "no_attributes": true, "significant_changes_only": false]) { [weak self] success, res in
            guard let self else { return }
            self.historyLoading = false
            guard success, let res = res as? JSONObject else { return }
            let pts: [HistoryPoint] = (res[bId] as? [JSONObject] ?? []).compactMap { p in
                guard let v = p.str("s").flatMap(Double.init) else { return nil }
                return HistoryPoint(t: max(p.num("lu") ?? p.num("lc") ?? from, from), v: v)
            }
            let states = (res[cId] as? [JSONObject] ?? []).map { p in (t: p.num("lu") ?? p.num("lc") ?? from, s: p.str("s") ?? "") }
            let spans = Store.chargingSpans(states, from: from, to: to)
            self.history = HistorySeries(battery: pts, charging: spans, from: from, to: to)
        }
    }

    private var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent("TeslaStatus", isDirectory: true)
    }
    private var histFile: URL { supportDir.appendingPathComponent("history-\(backend).jsonl") }

    /// Cloud sources: the app records its own history. Keeps a year.
    private func readLocalHistory() {
        if isHA { return }
        if backend == "demo" { localHist = Demo.history(now: Date().timeIntervalSince1970); return }
        guard let text = try? String(contentsOf: histFile, encoding: .utf8) else { return }
        let cutoff = Date().timeIntervalSince1970 - 365 * 86400
        let dec = JSONDecoder()
        var recs: [HistRec] = []
        var dropped = false
        for line in text.split(separator: "\n") {
            guard let r = try? dec.decode(HistRec.self, from: Data(line.utf8)) else { continue }
            if r.t >= cutoff { recs.append(r) } else { dropped = true }
        }
        localHist = recs
        if dropped {
            let enc = JSONEncoder()
            let out = recs.compactMap { try? enc.encode($0) }.compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
            try? (out + "\n").write(to: histFile, atomically: true, encoding: .utf8)
        }
    }

    private func recordHistory() {
        if isHA || backend == "demo" || battery.isNaN { return }
        let t = Date().timeIntervalSince1970.rounded()
        if let last = localHist.last, last.b == battery, last.c == chargingState, t - last.t < 900 { return }
        let rec = HistRec(t: t, b: battery, c: chargingState)
        localHist.append(rec)
        guard let data = try? JSONEncoder().encode(rec) else { return }
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: histFile) {
            h.seekToEndOfFile()
            h.write(data + Data("\n".utf8))
            try? h.close()
        } else {
            try? (data + Data("\n".utf8)).write(to: histFile)
        }
    }

    private func loadLocalHistory() {
        let to = Date().timeIntervalSince1970, from = to - Double(historyHours) * 3600
        history = Store.series(localHist, from: from, to: to)
    }

    // MARK: actions

    func callService(_ domain: String, _ service: String, _ entity: String, _ data: JSONObject? = nil, label: String) {
        busy.insert(label)
        if !isHA {
            let key = String(entity.dropFirst("\(domain).\(prefix)_".count))
            Task { [weak self] in
                guard let self else { return }
                let (ok, msg) = await self.cloud.command(domain, service, key, data ?? [:])
                self.busy.remove(label)
                if !ok { self.showActionError(msg.isEmpty ? service : msg) }
            }
            return
        }
        var msg: JSONObject = ["type": "call_service", "domain": domain, "service": service, "target": ["entity_id": entity]]
        if let data { msg["service_data"] = data }
        send(msg, timeout: 30) { [weak self] ok, err in
            guard let self else { return }
            self.busy.remove(label)
            if !ok { self.showActionError((err as? JSONObject)?.str("message") ?? "\(service) failed") }
        }
    }
    private func showActionError(_ msg: String) {
        actionError = msg
        if !popoverOpen { Notifier.shared.post("Command failed", msg) }
        errorTask?.cancel()
        errorTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { self?.actionError = "" }
        }
    }

    /// Two-step confirmation: the first click arms, the second (within 4 s) acts.
    func confirm(_ key: String, _ needed: Bool = true) -> Bool {
        if !needed || armed == key { armed = ""; return true }
        armed = key
        disarmTask?.cancel()
        disarmTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { self?.armed = "" }
        }
        return false
    }

    func toggleLock() { callService("lock", locked ? "unlock" : "lock", eid("lock", "lock"), label: "lock") }
    func lock() { callService("lock", "lock", eid("lock", "lock"), label: "lock") }
    func unlock() { callService("lock", "unlock", eid("lock", "lock"), label: "lock") }
    func toggleClimate() { callService("climate", climateOn ? "turn_off" : "turn_on", eid("climate", "climate"), label: "climate") }
    func climateOnNow() { callService("climate", "turn_on", eid("climate", "climate"), label: "climate") }
    func setPreset(_ p: String) { callService("climate", "set_preset_mode", eid("climate", "climate"), ["preset_mode": p], label: "climate") }
    func setTemp(_ t: Double) {
        let lo = attrNum("climate", "climate", "min_temp"), hi = attrNum("climate", "climate", "max_temp")
        let v = min(hi.isNaN ? 82.5 : hi, max(lo.isNaN ? 59 : lo, t))
        callService("climate", "set_temperature", eid("climate", "climate"), ["temperature": v], label: "temp")
    }
    /// Heaters are usually selects (off/low/medium/high); HA's Tessie
    /// integration has the steering wheel heater as an on/off switch.
    func heaterLevel(_ key: String) -> String {
        if has("select", key) { return sv("select", key) }
        if has("switch", key) { return sv("switch", key) }
        return ""
    }
    func cycleHeater(_ key: String) {
        if !has("select", key) && has("switch", key) {
            callService("switch", isOn("switch", key) ? "turn_off" : "turn_on", eid("switch", key), label: key)
            return
        }
        let opts = (attr("select", key, "options") as? [String]) ?? ["off", "low", "medium", "high"]
        let i = opts.firstIndex(of: sv("select", key)) ?? -1
        callService("select", "select_option", eid("select", key), ["option": opts[(i + 1) % opts.count]], label: key)
    }
    func toggleDefrost() { callService("switch", isOn("switch", "defrost") ? "turn_off" : "turn_on", eid("switch", "defrost"), label: "defrost") }
    func toggleSentry() { callService("switch", sentry ? "turn_off" : "turn_on", eid("switch", "sentry_mode"), label: "sentry") }
    func flashLights() { callService("button", "press", eid("button", "flash_lights"), label: "flash") }
    func wake() { callService("button", "press", eid("button", "wake"), label: "wake") }
    func homelink() { callService("button", "press", eid("button", "homelink"), label: "homelink") }
    func toggleChargePort() {
        callService("cover", sv("cover", "charge_port_door") == "open" ? "close_cover" : "open_cover", eid("cover", "charge_port_door"), label: "port")
    }
    func openFrunk() { callService("cover", "open_cover", eid("cover", "frunk"), label: "frunk") }
    func openTrunk() { callService("cover", "open_cover", eid("cover", "trunk"), label: "trunk") }
    func closeTrunk() { callService("cover", "close_cover", eid("cover", "trunk"), label: "trunk") }
    func toggleCharging() { callService("switch", charging ? "turn_off" : "turn_on", eid("switch", "charge"), label: "charge") }
    func setChargeLimit(_ v: Double) { callService("number", "set_value", eid("number", "charge_limit"), ["value": v.rounded()], label: "limit") }

    /// Cloud sources don't know where home is; HA uses its own home zone.
    func setHomeHere() {
        guard !lat.isNaN else { return }
        Pref.d.set(String(lat), forKey: "homeLat")
        Pref.d.set(String(lon), forKey: "homeLon")
        cloud.homeLat = lat
        cloud.homeLon = lon
        cloud.refreshSoon()
    }

    // MARK: notifications

    private func checkNotifications() {
        guard hasData else { return }
        let cs = chargingState
        if Pref.bool("notifyChargeDone") && prevCharging == "charging" && cs != "charging" && ok(cs) {
            let kwh = energyAdded
            let cost = costApplies && !costOf(kwh).isNaN ? " · ≈ " + money(costOf(kwh)) : ""
            let added = kwh.isNaN ? "" : "\nAdded \(fmt(kwh, 1)) kWh" + cost
            if cs == "complete" {
                Notifier.shared.post("Charging complete", "\(carName) is at \(Int(battery.rounded()))% (\(fmtRange))" + added)
            } else if battery < chargeLimit - 1 {
                Notifier.shared.post("Charging stopped",
                                     "\(carName) stopped at \(Int(battery.rounded()))% — limit is \(Int(chargeLimit.rounded()))%" + added)
            }
        }
        if ok(cs) { prevCharging = cs }

        let bad = !atHome && !userPresent && (!openings.isEmpty || (ok(sv("lock", "lock")) && !locked))
        if bad {
            if openSince == 0 { openSince = Date().timeIntervalSince1970 }
        } else {
            openSince = 0
            openNotified = false
        }

        if hotCabin && Pref.bool("notifyHotCabin") && !hotNotified {
            hotNotified = true
            Notifier.shared.post("\(carName) is hot inside", "Cabin is \(Int(insideTemp.rounded()))\(tempUnit) and climate is off.", category: "hot")
        } else if !insideTemp.isNaN && (climateOn || insideTemp < hotThreshold - (tempUnit == "°C" ? 3 : 5)) {
            hotNotified = false
        }
    }

    private func checkLeftOpen() {
        if Pref.bool("notifyLeftOpen") && openSince > 0 && !openNotified && Date().timeIntervalSince1970 - openSince > 600 {
            openNotified = true
            Notifier.shared.post("\(carName) needs attention", warnings.joined(separator: "\n"))
        }
    }

    // MARK: place name (Apple's geocoder, throttled)

    private func reverseGeocode() {
        guard !lat.isNaN, !atHome else { return }
        if !geoLat.isNaN && abs(geoLat - lat) < 0.0015 && abs(geoLon - lon) < 0.0015 { return }
        geoLat = lat
        geoLon = lon
        let loc = CLLocation(latitude: lat, longitude: lon)
        Task { [weak self] in
            let marks = try? await CLGeocoder().reverseGeocodeLocation(loc)
            guard let self, let p = marks?.first else { return }
            if let poi = p.areasOfInterest?.first, !poi.isEmpty { self.streetName = poi; return }
            let street = p.thoroughfare ?? p.subLocality ?? ""
            let town = p.locality ?? ""
            self.streetName = [street, town].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    // MARK: car picture (Tesla's configurator render, cached)

    private var cacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("TeslaStatus", isDirectory: true)
    }

    /// Tesla's compositor answers options it can't draw (newer paints such as
    /// Stealth Grey, Ultra Red, Quicksilver) with only the car's shadow. The
    /// car fills the middle of the picture and the shadow sits below it, so
    /// with nothing visible in the middle band, use the drawn car instead.
    /// The render is mostly empty space around the car: keep the car's box,
    /// the same crop as the Plasma widget (CarRender.qml).
    static func cropped(_ img: NSImage) -> NSImage {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
        let sx = Double(cg.width) / 1440, sy = Double(cg.height) / 810
        let box = CGRect(x: 300 * sx, y: 200 * sy, width: 860 * sx, height: 390 * sy).integral
        guard let part = cg.cropping(to: box) else { return img }
        return NSImage(cgImage: part, size: NSSize(width: part.width, height: part.height))
    }

    static func showsCar(_ img: NSImage) -> Bool {
        let w = 64, h = 36
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return true }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        var hits = 0
        for y in Int(Double(h) * 0.2)..<Int(Double(h) * 0.55) {   // rows from the top
            for x in 0..<w {
                guard let c = rep.colorAt(x: x, y: y) else { continue }
                let lum = 0.3 * c.redComponent + 0.59 * c.greenComponent + 0.11 * c.blueComponent
                if c.alphaComponent > 0.5 && lum < 0.85 { hits += 1 }
            }
        }
        return hits > w / 4
    }

    func fetchCarImage() {
        var codes = ["trimCode", "paintCode", "wheelCode", "interiorCode"].map { Pref.str($0) }
        // The demo car shows a Pearl White Model Y unless you've picked your own.
        if Pref.backend == "demo" && codes[1].isEmpty { codes = ["MTY48", "PPSW", "WY19P", "IPB7"] }
        guard Pref.bool("useRender"), !codes[1].isEmpty else { carImage = nil; return }
        let model = Pref.str("carModel").isEmpty ? "my" : Pref.str("carModel")
        // Tesla draws the newer paints (Stealth Grey, Ultra Red...) only with a
        // full set of options; with the paint alone it returns just the shadow.
        if model == "my" {
            let fill = ["MTY48", "", "WY19P", "IPB7"]
            for i in codes.indices where codes[i].isEmpty { codes[i] = fill[i] }
        }
        let used = codes.filter { !$0.isEmpty }
        let file = cacheDir.appendingPathComponent("render_\(model)_\(used.joined(separator: "_")).png")
        if let img = NSImage(contentsOf: file), Self.showsCar(img) { carImage = Self.cropped(img); return }
        let url = "https://static-assets.tesla.com/configurator/compositor?context=design_studio_2&options="
            + used.map { "$" + $0 }.joined(separator: ",") + "&view=STUD_3QTR&model=\(model)&size=1440&bkba_opt=1"
        guard let u = URL(string: url) else { return }
        Task { [weak self] in
            var r = URLRequest(url: u, timeoutInterval: 20)
            r.setValue("Mozilla/5.0 (tesla-status)", forHTTPHeaderField: "User-Agent")
            let result = try? await URLSession.shared.data(for: r)
            guard let (data, resp) = result.map({ ($0.0, $0.1) }),
                  (resp as? HTTPURLResponse)?.statusCode == 200, let img = NSImage(data: data),
                  Self.showsCar(img) else {
                self?.carImage = nil
                return
            }
            guard let self else { return }
            try? FileManager.default.createDirectory(at: self.cacheDir, withIntermediateDirectories: true)
            try? data.write(to: file)
            self.carImage = Self.cropped(img)
        }
    }
}
