import Foundation

/// Polls a cloud Tesla service (Tessie or Teslemetry) and translates its
/// Fleet-API-style vehicle data into Home Assistant-shaped entities, so the
/// rest of the app doesn't care where the data came from. Commands arrive as
/// HA-style service calls and are translated to the service's own API.
/// (Port of the Plasma widget's RestBackend.qml.)
@MainActor
final class CloudBackend {
    var service = ""            // "tessie" | "teslemetry" | "demo"
    var token = ""
    var vin = ""                // empty = first vehicle on the account
    var prefix = "car"
    var homeLat = Double.nan
    var homeLon = Double.nan
    var fast = false            // poll more often (popover open)

    var onSnapshot: @MainActor ([String: Val], Double) -> Void = { _, _ in }
    var onFailed: @MainActor (String, Bool) -> Void = { _, _ in }
    var onConnected: @MainActor () -> Void = {}

    private(set) var activeVin = ""
    private(set) var displayName = ""
    private(set) var raw: JSONObject?
    private(set) var online = false
    private var loop: Task<Void, Never>?
    private var nextPoll = Date.distantFuture
    private var notBefore = Date.distantPast    // rate limited or failing: don't ask before this
    private var failDelay = CloudBackend.firstFailDelay
    private var retryAfter: Double?             // from the last response, if it had one

    nonisolated static let firstFailDelay: Double = 60
    nonisolated static let maxFailDelay: Double = 900
    /// How long to wait after a failed request: doubles with each failure in a
    /// row up to 15 min, and never less than the server asked for (Retry-After).
    nonisolated static func failWait(_ current: Double, retryAfter: Double?) -> (wait: Double, next: Double) {
        (max(current, retryAfter ?? 0), min(current * 2, maxFailDelay))
    }

    var base: String { service == "tessie" ? "https://api.tessie.com" : "https://api.teslemetry.com" }
    var serviceName: String { service == "tessie" ? "Tessie" : service == "demo" ? "Demo" : "Teslemetry" }

    func start() {
        stop()
        guard !token.isEmpty else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        raw = nil
        activeVin = ""
        notBefore = .distantPast
        failDelay = CloudBackend.firstFailDelay
    }

    func refreshSoon() {
        let t = max(Date().addingTimeInterval(5), notBefore)
        if t < nextPoll { nextPoll = t }
    }

    /// A request failed: wait before the next one, longer each time.
    private func backOff() -> Double {
        let (wait, next) = CloudBackend.failWait(failDelay, retryAfter: retryAfter)
        failDelay = next
        notBefore = Date().addingTimeInterval(wait)
        return wait
    }

    private func succeeded() {
        failDelay = CloudBackend.firstFailDelay
        notBefore = .distantPast
    }

    // MARK: HTTP

    func request(_ method: String, _ path: String, _ body: JSONObject? = nil) async -> (Int, Any?) {
        let (status, data, wait) = await HTTP.fetch(base + path, method: method, token: token, body: body)
        retryAfter = wait
        return (status, data)
    }

    func httpError(_ status: Int, _ data: Any?) -> String {
        switch status {
        case 0: return "Can't reach \(serviceName)"
        case 401: return "\(serviceName) rejected the API token"
        case 402: return "\(serviceName): out of credits"
        case 403: return "\(serviceName): token lacks permission"
        case 429: return "\(serviceName): rate limited, retrying"
        default:
            let d = data as? JSONObject ?? [:]
            let m = d.str("error_description") ?? d.str("error") ?? d.str("message")
            return "\(serviceName): " + (m ?? "HTTP \(status)")
        }
    }

    /// Tesla Fleet API request for this car; both Tessie and Teslemetry accept these.
    func fleet(_ method: String, _ sub: String, _ body: JSONObject? = nil) async -> (Int, Any?) {
        if activeVin.isEmpty { return (0, nil) }
        if service == "demo" {
            let r: Any
            if method == "GET" { r = Demo.schedules() } else {
                let (ok, reason) = Demo.command(sub.hasPrefix("/command/") ? String(sub.dropFirst(9)) : sub, body ?? [:])
                r = ["result": ok, "reason": reason] as JSONObject
            }
            return (200, ["response": r] as JSONObject)
        }
        return await request(method, "/api/1/vehicles/\(activeVin)" + sub, body)
    }

    // MARK: polling

    private func run() async {
        if service == "demo" {
            activeVin = "DEMO"
        } else {
            activeVin = vin
            while activeVin.isEmpty {
                if Task.isCancelled { return }
                let (status, data) = await request("GET", service == "tessie" ? "/vehicles" : "/api/1/vehicles")
                if Task.isCancelled { return }
                if status == 200, let d = data as? JSONObject {
                    let list = (service == "tessie" ? d["results"] : d["response"]) as? [JSONObject] ?? []
                    guard let v = list.first?.str("vin") else {
                        onFailed("No vehicles on this \(serviceName) account", true)
                        return
                    }
                    activeVin = v
                    succeeded()
                } else {
                    onFailed(httpError(status, data), status == 401)
                    if status == 401 { return }
                    nextPoll = Date().addingTimeInterval(backOff())
                    await sleepUntilDue()
                }
            }
        }
        while !Task.isCancelled {
            guard let delay = await poll() else { return }
            nextPoll = Date().addingTimeInterval(delay)
            await sleepUntilDue()
        }
    }

    private func sleepUntilDue() async {
        while !Task.isCancelled && Date() < nextPoll {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// Tessie serves its own cache and never wakes the car. Teslemetry's
    /// vehicle_data with use_cache=true is free while its cache is fresh or the
    /// car sleeps, so poll gently, and faster only when it matters.
    private func interval() -> Double {
        let shift = raw?.obj("drive_state").str("shift_state") ?? ""
        let active = fast || ["D", "R", "N"].contains(shift)
            || raw?.obj("charge_state").str("charging_state") == "Charging"
        return active ? 60 : (service == "tessie" ? 120 : 300)
    }

    private func demoSnapshot() {
        let d = Demo.vehicle(now: Date())
        raw = d
        online = !Demo.isAsleep
        displayName = d.str("display_name") ?? "Demo"
        onConnected()
        onSnapshot(translate(d), dataTime(d))
    }

    /// Returns seconds until the next poll, or nil to stop.
    private func poll() async -> Double? {
        if service == "demo" {
            demoSnapshot()
            return interval()
        }
        let endpoints = urlEncode("charge_state;climate_state;closures_state;drive_state;gui_settings;location_data;vehicle_config;vehicle_state")
        let path = service == "tessie"
            ? "/\(activeVin)/state?use_cache=true"
            : "/api/1/vehicles/\(activeVin)/vehicle_data?use_cache=true&endpoints=\(endpoints)"
        let (status, data) = await request("GET", path)
        if Task.isCancelled { return nil }
        if status == 200, let obj = data as? JSONObject {
            succeeded()
            let vehicle: JSONObject? = service == "tessie" ? obj : (obj["response"] as? JSONObject)
            if let d = vehicle {
                raw = d
                if service == "tessie" { online = d.str("state") == "online" }
                else { online = d.str("state").map { $0 == "online" } ?? true }
                displayName = d.str("display_name") ?? d.obj("vehicle_state").str("vehicle_name") ?? displayName
                onConnected()
                onSnapshot(translate(d), dataTime(d))
            }
            return interval()
        } else if status == 408 {
            succeeded()
            // Teslemetry: asleep and nothing cached. Keep showing what we have.
            online = false
            if let raw { onSnapshot(translate(raw), dataTime(raw)) }
            else { onFailed("Car is asleep; waiting for data", false) }
            return interval()
        } else {
            onFailed(httpError(status, data), status == 401 || status == 403)
            return status == 401 ? nil : backOff()
        }
    }

    private func dataTime(_ d: JSONObject) -> Double {
        let ts = d.obj("charge_state").num("timestamp") ?? d.obj("vehicle_state").num("timestamp")
            ?? d.obj("drive_state").num("timestamp")
        return ts.map { $0 / 1000 } ?? Date().timeIntervalSince1970
    }

    // MARK: translation

    func translate(_ d: JSONObject) -> [String: Val] {
        let cs = d.obj("charge_state"), cl = d.obj("climate_state"), dr = d.obj("drive_state")
        let vs = d.obj("vehicle_state"), gui = d.obj("gui_settings")
        let km = (gui.str("gui_distance_units") ?? "").lowercased().contains("km")
        let fahrenheit = (gui.str("gui_temperature_units") ?? "F") == "F"
        let bar = (gui.str("gui_tirepressure_units") ?? "").lowercased().contains("bar")
        func dist(_ v: Double?) -> Double? { v.map { km ? $0 * 1.609344 : $0 } }
        func temp(_ v: Double?) -> Double? { v.map { fahrenheit ? $0 * 9 / 5 + 32 : $0 } }
        func tire(_ v: Double?) -> Double? { v.map { bar ? $0 : $0 * 14.5038 } }
        let dU = km ? "km" : "mi", sU = km ? "km/h" : "mph", tU = fahrenheit ? "°F" : "°C"
        let nowS = Date().timeIntervalSince1970
        func iso(_ min: Double?) -> String? { min.map { ISO.string(Date(timeIntervalSince1970: nowS + $0 * 60)) } }
        let name = displayName.isEmpty ? "Tesla" : displayName
        let hLat = service == "demo" ? Demo.homeLat : homeLat
        let hLon = service == "demo" ? Demo.homeLon : homeLon
        let p = self.prefix

        var e: [String: Val] = [:]
        func put(_ domain: String, _ key: String, _ s: String?, _ a: JSONObject = [:]) {
            e[domain + "." + p + "_" + key] = Val(s: s ?? "unknown", a: a)
        }
        func onoff(_ v: Bool?) -> String? { v.map { $0 ? "on" : "off" } }
        func sensor(_ key: String, _ v: Double?, _ unit: String = "", _ extra: JSONObject = [:]) {
            var a: JSONObject = ["unit_of_measurement": unit]
            for (k, x) in extra { a[k] = x }
            put("sensor", key, v.map(numStr), a)
        }
        func open(_ v: Double?) -> String? { v.map { $0 != 0 ? "on" : "off" } }

        // presence / status
        put("binary_sensor", "status", onoff(online))
        put("binary_sensor", "user_present", onoff(vs.bool("is_user_present")))
        put("binary_sensor", "preconditioning", onoff(cl.bool("is_preconditioning")))
        let chState = cs.str("charging_state")
        put("binary_sensor", "charge_cable", chState.map { $0 != "Disconnected" ? "on" : "off" })
        put("binary_sensor", "front_driver_window", open(vs.num("fd_window")))
        put("binary_sensor", "front_passenger_window", open(vs.num("fp_window")))
        put("binary_sensor", "rear_driver_window", open(vs.num("rd_window")))
        put("binary_sensor", "rear_passenger_window", open(vs.num("rp_window")))
        put("binary_sensor", "front_driver_door", open(vs.num("df")))
        put("binary_sensor", "rear_driver_door", open(vs.num("dr")))
        put("binary_sensor", "front_passenger_door", open(vs.num("pf")))
        put("binary_sensor", "rear_passenger_door", open(vs.num("pr")))
        for (t, s) in [("front_left", "fl"), ("front_right", "fr"), ("rear_left", "rl"), ("rear_right", "rr")] {
            let soft = vs.bool("tpms_soft_warning_" + s), hard = vs.bool("tpms_hard_warning_" + s)
            put("binary_sensor", "tire_pressure_warning_" + t,
                soft == nil && hard == nil ? nil : onoff((soft ?? false) || (hard ?? false)))
            let pr = tire(vs.num("tpms_pressure_" + s))
            sensor("tire_pressure_" + t, pr.map { bar ? ($0 * 100).rounded() / 100 : $0.rounded() }, bar ? "bar" : "psi")
        }

        // climate
        let kModes = ["off", "keep", "dog", "camp"]
        let lo = temp(cl.num("min_avail_temp") ?? 15) ?? 59
        let hi = temp(cl.num("max_avail_temp") ?? 28) ?? 82
        let keeper = ["off": 0, "on": 1, "dog": 2, "camp": 3][cl.str("climate_keeper_mode") ?? "off"] ?? 0
        var ca: JSONObject = ["min_temp": lo, "max_temp": hi, "preset_mode": kModes[keeper], "preset_modes": kModes]
        if let t = temp(cl.num("driver_temp_setting")) { ca["temperature"] = (t * 2).rounded() / 2 }
        if let t = temp(cl.num("inside_temp")) { ca["current_temperature"] = t }
        put("climate", "climate", cl.bool("is_climate_on").map { $0 ? "heat_cool" : "off" }, ca)
        sensor("inside_temperature", temp(cl.num("inside_temp")), tU)
        sensor("outside_temperature", temp(cl.num("outside_temp")), tU)
        sensor("driver_temperature_setting", temp(cl.num("driver_temp_setting")), tU)
        let defrost: Bool? = cl.num("defrost_mode").map { $0 > 0 } ?? cl.bool("is_front_defroster_on")
        put("switch", "defrost", onoff(defrost))
        let levels = ["off", "low", "medium", "high"]
        func level(_ v: Double?) -> String? {
            v.map { let i = Int($0); return i >= 0 && i < levels.count ? levels[i] : "off" }
        }
        put("select", "seat_heater_front_left", level(cl.num("seat_heater_left")), ["options": levels])
        put("select", "seat_heater_front_right", level(cl.num("seat_heater_right")), ["options": levels])
        if let w = cl.num("steering_wheel_heat_level") {
            let wl = ["off", "low", "low", "high"], i = Int(w)
            put("select", "steering_wheel_heater", i >= 0 && i < wl.count ? wl[i] : "off", ["options": ["off", "low", "high"]])
        }

        // body
        put("lock", "lock", vs.bool("locked").map { $0 ? "locked" : "unlocked" })
        put("lock", "charge_cable_lock", cs.str("charge_port_latch").map { $0 == "Engaged" ? "locked" : "unlocked" })
        let anyWindow = ["fd_window", "fp_window", "rd_window", "rp_window"].contains { (vs.num($0) ?? 0) != 0 }
        put("cover", "windows", vs.has("fd_window") ? (anyWindow ? "open" : "closed") : nil)
        put("cover", "charge_port_door", cs.bool("charge_port_door_open").map { $0 ? "open" : "closed" })
        put("cover", "frunk", vs.num("ft").map { $0 != 0 ? "open" : "closed" })
        put("cover", "trunk", vs.num("rt").map { $0 != 0 ? "open" : "closed" })
        put("switch", "sentry_mode", onoff(vs.bool("sentry_mode")))
        for b in ["flash_lights", "honk_horn", "wake", "homelink"] { put("button", b, "unknown") }
        let su = vs.obj("software_update")
        let installed = (vs.str("car_version") ?? "").split(separator: " ").first.map(String.init) ?? ""
        let latest = su.str("version").flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? installed
        put("update", "update", (su.str("status") ?? "").isEmpty ? "off" : "on",
            ["installed_version": installed, "latest_version": latest])
        if let o = dist(vs.num("odometer")) { sensor("odometer", o.rounded(), dU) }

        // charging
        let cmap = ["Charging": "charging", "Complete": "complete", "Disconnected": "disconnected",
                    "Stopped": "stopped", "Starting": "starting", "NoPower": "no_power"]
        put("sensor", "charging", chState.map { cmap[$0] ?? $0.lowercased() })
        put("switch", "charge", chState.map { $0 == "Charging" || $0 == "Starting" ? "on" : "off" })
        sensor("battery_level", cs.num("battery_level"), "%", ["friendly_name": name + " Battery level"])
        sensor("battery_range", dist(cs.num("battery_range")), dU)
        put("number", "charge_limit", cs.num("charge_limit_soc").map(numStr),
            ["min": cs.num("charge_limit_soc_min") ?? 50, "max": cs.num("charge_limit_soc_max") ?? 100, "unit_of_measurement": "%"])
        put("number", "charge_current", cs.num("charge_current_request").map(numStr), ["unit_of_measurement": "A"])
        sensor("charge_energy_added", cs.num("charge_energy_added"), "kWh")
        sensor("charger_power", cs.num("charger_power"), "kW")
        sensor("charger_voltage", cs.num("charger_voltage"), "V")
        sensor("charger_current", cs.num("charger_actual_current"), "A")
        sensor("charge_rate", dist(cs.num("charge_rate")), sU)
        let hoursToFull = cs.num("time_to_full_charge") ?? 0
        put("sensor", "time_to_full_charge", hoursToFull > 0 ? iso(hoursToFull * 60) : nil)
        put("sensor", "fast_charger_type", cs.str("fast_charger_type").flatMap { $0.isEmpty ? nil : $0 })

        // driving / navigation
        let shift = dr.str("shift_state")
        put("sensor", "shift_state", shift.map { $0.lowercased() } ?? "p")
        var speed: Double? = nil
        if let sp = dist(dr.num("speed")) { speed = sp.rounded() } else if shift == nil { speed = 0 }
        sensor("speed", speed, sU)
        sensor("power", dr.num("power"), "kW")
        let dest = dr.str("active_route_destination")
        let routing = dest != nil
        put("sensor", "destination", dest)
        sensor("distance_to_arrival", routing ? dist(dr.num("active_route_miles_to_arrival")) : nil, dU)
        put("sensor", "time_to_arrival", routing ? iso(dr.num("active_route_minutes_to_arrival")) : nil)
        sensor("state_of_charge_at_arrival", routing ? dr.num("active_route_energy_at_arrival") : nil, "%")
        sensor("traffic_delay", routing ? dr.num("active_route_traffic_minutes_delay") : nil, "min")
        if let la = dr.num("latitude"), let lo = dr.num("longitude") {
            let home = !hLat.isNaN && haversine(la, lo, hLat, hLon) < 150
            put("device_tracker", "location", home ? "home" : "not_home", ["latitude": la, "longitude": lo])
        }
        if routing, let la = dr.num("active_route_latitude"), let lo = dr.num("active_route_longitude") {
            put("device_tracker", "route", "not_home", ["latitude": la, "longitude": lo])
        }
        if !hLat.isNaN { e["zone.home"] = Val(s: "0", a: ["latitude": hLat, "longitude": hLon]) }
        return e
    }

    // MARK: commands

    /// HA-style service call -> (Tessie command, Teslemetry command, Teslemetry body).
    func translateCommand(_ domain: String, _ svc: String, _ key: String, _ data: JSONObject) -> (String, String, JSONObject?)? {
        let gui = raw?.obj("gui_settings") ?? [:]
        let isF = (gui.str("gui_temperature_units") ?? "F") == "F"
        func toC(_ t: Double) -> Double { isF ? (t - 32) * 5 / 9 : t }
        var loc: JSONObject = [:]
        if let la = raw?.obj("drive_state").num("latitude"), let lo = raw?.obj("drive_state").num("longitude") {
            loc = ["lat": la, "lon": lo]
        }
        func with(_ a: JSONObject) -> JSONObject { a.merging(loc) { x, _ in x } }

        switch "\(domain).\(key).\(svc)" {
        case "lock.lock.lock": return ("lock", "door_lock", nil)
        case "lock.lock.unlock": return ("unlock", "door_unlock", nil)
        case "climate.climate.turn_on": return ("start_climate", "auto_conditioning_start", nil)
        case "climate.climate.turn_off": return ("stop_climate", "auto_conditioning_stop", nil)
        case "climate.climate.set_temperature":
            let c = (toC(data.num("temperature") ?? 70) * 2).rounded() / 2
            return ("set_temperatures?temperature=\(numStr(c))", "set_temps", ["driver_temp": c, "passenger_temp": c])
        case "climate.climate.set_preset_mode":
            let m = ["off": 0, "keep": 1, "dog": 2, "camp": 3][data.str("preset_mode") ?? ""] ?? 0
            return ("set_climate_keeper_mode?mode=\(m)", "set_climate_keeper_mode", ["climate_keeper_mode": m])
        case "switch.defrost.turn_on": return ("start_max_defrost", "set_preconditioning_max", ["on": true, "manual_override": true])
        case "switch.defrost.turn_off": return ("stop_max_defrost", "set_preconditioning_max", ["on": false, "manual_override": true])
        case "switch.sentry_mode.turn_on": return ("enable_sentry", "set_sentry_mode", ["on": true])
        case "switch.sentry_mode.turn_off": return ("disable_sentry", "set_sentry_mode", ["on": false])
        case "switch.charge.turn_on": return ("start_charging", "charge_start", nil)
        case "switch.charge.turn_off": return ("stop_charging", "charge_stop", nil)
        case "number.charge_limit.set_value":
            let v = Int((data.num("value") ?? 80).rounded())
            return ("set_charge_limit?percent=\(v)", "set_charge_limit", ["percent": v])
        case "cover.charge_port_door.open_cover": return ("open_charge_port", "charge_port_door_open", nil)
        case "cover.charge_port_door.close_cover": return ("close_charge_port", "charge_port_door_close", nil)
        case "cover.frunk.open_cover": return ("activate_front_trunk", "actuate_trunk", ["which_trunk": "front"])
        case "cover.trunk.open_cover", "cover.trunk.close_cover":
            return ("activate_rear_trunk", "actuate_trunk", ["which_trunk": "rear"])
        case "cover.windows.open_cover": return ("vent_windows", "window_control", with(["command": "vent"]))
        case "cover.windows.close_cover": return ("close_windows", "window_control", with(["command": "close"]))
        case "button.flash_lights.press": return ("flash", "flash_lights", nil)
        case "button.honk_horn.press": return ("honk", "honk_horn", nil)
        case "button.homelink.press": return ("trigger_homelink", "trigger_homelink", loc)
        case "button.wake.press": return ("@wake", "@wake", nil)
        default: break
        }
        if domain == "select" && svc == "select_option" {
            let lvl = ["off": 0, "low": 1, "medium": 2, "high": 3][data.str("option") ?? ""] ?? 0
            if key == "steering_wheel_heater" {
                return (lvl > 0 ? "start_steering_wheel_heater" : "stop_steering_wheel_heater",
                        "remote_steering_wheel_heat_level_request", ["level": lvl == 3 ? 3 : lvl > 0 ? 1 : 0])
            }
            let seats = ["seat_heater_front_left": ("front_left", 0), "seat_heater_front_right": ("front_right", 1)]
            if let seat = seats[key] {
                return ("set_seat_heat?seat=\(seat.0)&level=\(lvl)", "remote_seat_heater_request", ["heater": seat.1, "level": lvl])
            }
        }
        return nil
    }

    /// Runs a command. Returns (succeeded, error message).
    func command(_ domain: String, _ svc: String, _ key: String, _ data: JSONObject) async -> (Bool, String) {
        guard let c = translateCommand(domain, svc, key, data) else { return (false, "Not supported by \(serviceName)") }
        if service == "demo" {
            let r = Demo.command(c.1, c.2 ?? [:])
            if r.0 { demoSnapshot() }
            return r
        }
        var result: (Int, Any?) = (0, nil)
        if service == "tessie" {
            // GET, as tessie_api (used by Home Assistant) does
            let path = c.0 == "@wake" ? "/\(activeVin)/wake"
                : "/\(activeVin)/command/\(c.0)" + (c.0.contains("?") ? "&" : "?") + "wait_for_completion=true"
            result = await request("GET", path)
        } else {
            let path = c.1 == "@wake" ? "/api/1/vehicles/\(activeVin)/wake_up" : "/api/1/vehicles/\(activeVin)/command/\(c.1)"
            result = await request("POST", path, c.2 ?? [:])
        }
        let (status, d) = result
        let obj = d as? JSONObject ?? [:]
        let resp = obj["response"] as? JSONObject
        let ok = service == "tessie"
            ? status == 200 && !obj.isEmpty && obj.bool("result") != false
            : status == 200 && !obj.isEmpty && resp?.bool("result") != false
        if ok { refreshSoon(); return (true, "") }
        let reason = resp?.str("reason") ?? obj.str("error_description") ?? obj.str("error") ?? obj.str("message")
        return (false, (reason?.isEmpty == false) ? reason! : httpError(status, d))
    }
}
