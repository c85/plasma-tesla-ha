import Foundation

/// A made-up car for the "Demo" data source: try the app without an account.
/// No network requests; nothing here is a real car. Its controls work: see command().
enum Demo {
    static let homeLat = 37.44466, homeLon = -122.16080     // downtown Palo Alto
    /// Screenshots of the Wake button (`--preview ... --asleep`): the car is asleep,
    /// parked and unplugged, with data from 20 minutes ago, until Wake.
    nonisolated(unsafe) static var asleep = false

    /// What the controls have changed. The demo car answers its controls the way a
    /// real one would, so trying the app (and a demo video) shows them working.
    /// Nothing is saved: quitting resets it. Same as the Windows and Linux demo car.
    struct State {
        var woke = false, locked = true, sentry = false, ft = 0, rt = 0, windows = 0
        var climateOn = false, target = 21.5, keeper = "off", defrost = 0, seatL = 1, seatR = 0, wheel = 0
        var inside = 21.5, climateSince = Date.distantPast   // cabin temperature when climate last switched, and when
        var charging = true, limit = 80.0, portOpen = true
    }
    nonisolated(unsafe) static var st = State()
    static let battery = 64.0

    static var isAsleep: Bool { asleep && !st.woke }
    /// Asleep in the screenshot means unplugged too.
    private static var plugged: Bool { !asleep }

    /// With climate on, the cabin heads to the set temperature over a few minutes.
    static func insideTemp(_ now: Date) -> Double {
        guard st.climateOn else { return st.inside }
        let k = exp(-now.timeIntervalSince(st.climateSince) / 120)
        return ((st.target + (st.inside - st.target) * k) * 10).rounded() / 10
    }
    private static func setClimate(_ on: Bool) {
        guard on != st.climateOn else { return }
        let now = Date()
        st.inside = insideTemp(now)
        st.climateOn = on
        st.climateSince = now
        if !on { st.keeper = "off"; st.defrost = 0 }
    }

    static func vehicle(now: Date) -> JSONObject {
        let sleeping = isAsleep
        let ts = (sleeping ? now.addingTimeInterval(-20 * 60) : now).timeIntervalSince1970 * 1000
        let charging = plugged && st.charging && st.limit > battery
        let cState = !plugged ? "Disconnected" : charging ? "Charging" : st.limit <= battery ? "Complete" : "Stopped"
        return [
            "state": sleeping ? "asleep" : "online", "display_name": "Starlight", "vin": "DEMO0000000000000",
            "charge_state": [
                "timestamp": ts, "battery_level": battery, "battery_range": 213.6,
                "charge_limit_soc": st.limit, "charge_limit_soc_min": 50, "charge_limit_soc_max": 100,
                "charging_state": cState, "charge_energy_added": plugged ? 9.4 : 0,
                "charger_power": charging ? 11 : 0,
                "charger_voltage": charging ? 240 : 0, "charger_actual_current": charging ? 46 : 0, "charge_rate": charging ? 36.2 : 0,
                "time_to_full_charge": charging ? ((st.limit - battery) * 7.5).rounded() / 100 : 0,
                "charge_port_door_open": st.portOpen && plugged, "charge_port_latch": plugged ? "Engaged" : "Disengaged",
                "fast_charger_type": "<invalid>", "charge_current_request": 48,
            ] as JSONObject,
            "climate_state": [
                "inside_temp": insideTemp(now), "outside_temp": 18, "driver_temp_setting": st.target, "is_climate_on": st.climateOn,
                "climate_keeper_mode": st.keeper, "min_avail_temp": 15, "max_avail_temp": 28,
                "seat_heater_left": st.seatL, "seat_heater_right": st.seatR, "steering_wheel_heat_level": st.wheel,
                "defrost_mode": st.defrost, "is_preconditioning": st.climateOn,
            ] as JSONObject,
            "drive_state": ["latitude": homeLat, "longitude": homeLon, "power": charging ? -11 : 0] as JSONObject,
            "vehicle_state": [
                "locked": st.locked, "sentry_mode": st.sentry, "df": 0, "dr": 0, "pf": 0, "pr": 0,
                "fd_window": st.windows, "fp_window": st.windows, "rd_window": st.windows, "rp_window": st.windows,
                "ft": st.ft, "rt": st.rt,
                "odometer": 8241.3, "car_version": "2026.44.1 demo", "software_update": ["status": ""] as JSONObject,
                "tpms_pressure_fl": 2.9, "tpms_pressure_fr": 2.9, "tpms_pressure_rl": 2.9, "tpms_pressure_rr": 2.85,
                "is_user_present": false,
            ] as JSONObject,
            "gui_settings": ["gui_distance_units": "mi/hr", "gui_temperature_units": "F", "gui_tirepressure_units": "Psi"] as JSONObject,
        ]
    }

    /// The car's schedules, as the Fleet API lists them.
    nonisolated(unsafe) static var chargeSchedules: [JSONObject] = [
        ["id": 1, "name": "Off-peak", "days_of_week": 127, "enabled": true, "start_enabled": true,
         "start_time": 23 * 60, "end_enabled": true, "end_time": 6 * 60, "one_time": false,
         "latitude": homeLat, "longitude": homeLon],
        ["id": 2, "name": "Weekend top-up", "days_of_week": 65, "enabled": false, "start_enabled": true,
         "start_time": 13 * 60, "end_enabled": false, "end_time": 0, "one_time": false,
         "latitude": homeLat, "longitude": homeLon],
    ]
    nonisolated(unsafe) static var preconditionSchedules: [JSONObject] = [
        ["id": 1, "name": "Work", "days_of_week": 62, "enabled": true, "precondition_time": 7 * 60 + 45,
         "one_time": false, "latitude": homeLat, "longitude": homeLon],
    ]

    static func schedules() -> JSONObject {
        [
            "charge_schedule_data": ["charge_schedules": chargeSchedules] as JSONObject,
            "preconditioning_schedule_data": ["precondition_schedules": preconditionSchedules] as JSONObject,
        ]
    }

    /// "All" or "Monday,Friday", as the app sends days_of_week, back to bits (bit 0 = Sunday).
    static func dayBits(_ v: Any?) -> Int {
        if let n = v as? Int { return n }
        guard let s = v as? String else { return 0 }
        if s == "All" { return 127 }
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return s.split(separator: ",").reduce(0) { b, d in
            guard let i = names.firstIndex(of: d.trimmingCharacters(in: .whitespaces)) else { return b }
            return b | (1 << i)
        }
    }
    private static func save(_ list: inout [JSONObject], _ b: JSONObject, _ fields: JSONObject) {
        let id = b.num("id").map { Int($0) } ?? (list.compactMap { $0.num("id") }.max().map { Int($0) } ?? 0) + 1
        var s: JSONObject = ["id": id, "name": b.str("name") ?? "", "days_of_week": dayBits(b["days_of_week"]),
                             "enabled": b.bool("enabled") ?? false, "one_time": b.bool("one_time") ?? false,
                             "latitude": b["lat"] ?? NSNull(), "longitude": b["lon"] ?? NSNull()]
        s.merge(fields) { _, new in new }
        if let i = list.firstIndex(where: { $0.num("id").map { Int($0) } == id }) { list[i] = s } else { list.append(s) }
    }

    /// A Fleet API command (Teslemetry's names and bodies), applied to the demo car.
    /// Returns (succeeded, reason).
    static func command(_ name: String, _ b: JSONObject) -> (Bool, String) {
        if name == "@wake" { st.woke = true; return (true, "") }
        if isAsleep { return (false, "The car is asleep. Wake it first.") }
        let level = Int(b.num("level") ?? 0)
        switch name {
        case "door_lock": st.locked = true
        case "door_unlock": st.locked = false
        case "auto_conditioning_start": setClimate(true)
        case "auto_conditioning_stop": setClimate(false)
        case "set_temps":
            st.inside = insideTemp(Date()); st.climateSince = Date()
            st.target = b.num("driver_temp") ?? st.target
        case "set_climate_keeper_mode":
            let modes = ["off", "on", "dog", "camp"]
            let m = Int(b.num("climate_keeper_mode") ?? 0)
            st.keeper = modes.indices.contains(m) ? modes[m] : "off"
            if st.keeper != "off" { setClimate(true) }
        case "set_preconditioning_max":
            let on = b.bool("on") ?? false
            if on { setClimate(true) }
            st.defrost = on ? 2 : 0
        case "remote_seat_heater_request":
            if Int(b.num("heater") ?? 0) == 0 { st.seatL = level } else { st.seatR = level }
        case "remote_steering_wheel_heat_level_request": st.wheel = level
        case "set_sentry_mode": st.sentry = b.bool("on") ?? false
        case "charge_start":
            if !plugged { return (false, "The charge cable isn't plugged in.") }
            if st.limit <= battery { return (false, "Already at the charge limit.") }
            st.charging = true
        case "charge_stop": st.charging = false
        case "set_charge_limit": st.limit = max(50, min(100, b.num("percent") ?? st.limit))
        case "charge_port_door_open": st.portOpen = true
        case "charge_port_door_close":
            if plugged { return (false, "The charge cable is plugged in.") }
            st.portOpen = false
        case "actuate_trunk":
            if b.str("which_trunk") == "front" { st.ft = 1 }     // the frunk closes by hand
            else { st.rt = st.rt == 0 ? 1 : 0 }
        case "window_control": st.windows = b.str("command") == "vent" ? 1 : 0
        case "flash_lights", "honk_horn", "trigger_homelink": break
        case "add_charge_schedule":
            save(&chargeSchedules, b, ["start_enabled": b.bool("start_enabled") ?? false, "start_time": b["start_time"] ?? 0,
                                       "end_enabled": b.bool("end_enabled") ?? false, "end_time": b["end_time"] ?? 0])
        case "add_precondition_schedule":
            save(&preconditionSchedules, b, ["precondition_time": b["precondition_time"] ?? 0])
        case "remove_charge_schedule":
            chargeSchedules.removeAll { $0.num("id") == b.num("id") }
        case "remove_precondition_schedule":
            preconditionSchedules.removeAll { $0.num("id") == b.num("id") }
        default: return (false, "The demo car doesn't do that.")
        }
        return (true, "")
    }

    /// A believable week: daytime driving drains, overnight charging refills,
    /// and the current session is charging toward the 80% limit.
    static func history(now: Double) -> [HistRec] {
        var out: [HistRec] = []
        var b = 78.0
        var t = now - 7 * 86400
        let cal = Calendar.current
        while t < now - 9000 {
            let h = cal.component(.hour, from: Date(timeIntervalSince1970: t))
            var c = "complete"
            if h >= 23 || h < 2 { b = min(80, b + 2.2); c = b < 80 ? "charging" : "complete" }
            else if (h >= 8 && h < 9) || (h >= 17 && h < 18) { b -= 2.4; c = "disconnected" }
            else if h >= 9 && h < 17 { c = "disconnected" }
            out.append(HistRec(t: t.rounded(), b: b.rounded(), c: c))
            t += 900
        }
        let from = b
        for i in 1...4 {
            out.append(HistRec(t: (now - 9000 + Double(i) * 800).rounded(), b: (from - (from - 56) * Double(i) / 4).rounded(), c: "disconnected"))
        }
        for i in 0..<6 {
            out.append(HistRec(t: (now - 5400 + Double(i) * 900).rounded(), b: (56 + Double(i) * 1.6).rounded(), c: "charging"))
        }
        return out
    }
}

/// One local history record (cloud sources keep their own battery history).
/// Same JSON-lines format as the Plasma widget's history file.
struct HistRec: Codable {
    var t: Double
    var b: Double
    var c: String
}
