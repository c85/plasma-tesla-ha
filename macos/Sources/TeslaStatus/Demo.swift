import Foundation

/// A made-up car for the "Demo" data source: try the app without an account.
/// No network requests; nothing here is a real car.
enum Demo {
    static let homeLat = 37.44466, homeLon = -122.16080     // downtown Palo Alto
    /// Screenshots of the Wake button (`--preview ... --asleep`): the car is asleep,
    /// parked and unplugged, with data from 20 minutes ago.
    nonisolated(unsafe) static var asleep = false

    static func vehicle(now: Date) -> JSONObject {
        let ts = (asleep ? now.addingTimeInterval(-20 * 60) : now).timeIntervalSince1970 * 1000
        return [
            "state": asleep ? "asleep" : "online", "display_name": "Starlight", "vin": "DEMO0000000000000",
            "charge_state": [
                "timestamp": ts, "battery_level": 64, "battery_range": 213.6,
                "charge_limit_soc": 80, "charge_limit_soc_min": 50, "charge_limit_soc_max": 100,
                "charging_state": asleep ? "Disconnected" : "Charging", "charge_energy_added": asleep ? 0 : 9.4,
                "charger_power": asleep ? 0 : 11,
                "charger_voltage": asleep ? 0 : 240, "charger_actual_current": asleep ? 0 : 46, "charge_rate": asleep ? 0 : 36.2,
                "time_to_full_charge": asleep ? 0 : 1.2, "charge_port_door_open": !asleep, "charge_port_latch": asleep ? "Disengaged" : "Engaged",
                "fast_charger_type": "<invalid>", "charge_current_request": 48,
            ] as JSONObject,
            "climate_state": [
                "inside_temp": 21.5, "outside_temp": 18, "driver_temp_setting": 21.5, "is_climate_on": false,
                "climate_keeper_mode": "off", "min_avail_temp": 15, "max_avail_temp": 28,
                "seat_heater_left": 1, "seat_heater_right": 0, "steering_wheel_heat_level": 0, "defrost_mode": 0,
                "is_preconditioning": false,
            ] as JSONObject,
            "drive_state": ["latitude": homeLat, "longitude": homeLon, "power": asleep ? 0 : -11] as JSONObject,
            "vehicle_state": [
                "locked": true, "sentry_mode": false, "df": 0, "dr": 0, "pf": 0, "pr": 0,
                "fd_window": 0, "fp_window": 0, "rd_window": 0, "rp_window": 0, "ft": 0, "rt": 0,
                "odometer": 8241.3, "car_version": "2026.44.1 demo", "software_update": ["status": ""] as JSONObject,
                "tpms_pressure_fl": 2.9, "tpms_pressure_fr": 2.9, "tpms_pressure_rl": 2.9, "tpms_pressure_rr": 2.85,
                "is_user_present": false,
            ] as JSONObject,
            "gui_settings": ["gui_distance_units": "mi/hr", "gui_temperature_units": "F", "gui_tirepressure_units": "Psi"] as JSONObject,
        ]
    }

    static func schedules() -> JSONObject {
        [
            "charge_schedule_data": ["charge_schedules": [
                ["id": 1, "name": "Off-peak", "days_of_week": 127, "enabled": true, "start_enabled": true,
                 "start_time": 23 * 60, "end_enabled": true, "end_time": 6 * 60, "one_time": false,
                 "latitude": homeLat, "longitude": homeLon] as JSONObject,
                ["id": 2, "name": "Weekend top-up", "days_of_week": 65, "enabled": false, "start_enabled": true,
                 "start_time": 13 * 60, "end_enabled": false, "end_time": 0, "one_time": false,
                 "latitude": homeLat, "longitude": homeLon] as JSONObject,
            ]] as JSONObject,
            "preconditioning_schedule_data": ["precondition_schedules": [
                ["id": 1, "name": "Work", "days_of_week": 62, "enabled": true, "precondition_time": 7 * 60 + 45,
                 "one_time": false, "latitude": homeLat, "longitude": homeLon] as JSONObject,
            ]] as JSONObject,
        ]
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
