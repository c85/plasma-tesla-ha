import QtQuick
import "DemoData.js" as Demo

// Polls a cloud Tesla service (Tessie or Teslemetry) and translates its
// Fleet-API-style vehicle data into Home Assistant-shaped entities
// (entity_id -> {s, a}), so the rest of the widget doesn't care where the
// data came from. Commands arrive as HA service calls and are translated to
// the service's own command API.
Item {
    id: rest

    property string service: ""        // "tessie" | "teslemetry" | "demo" (made-up car, no network)
    property string token: ""
    property string vin: ""            // configured VIN; empty = first vehicle on the account
    property string prefix: "car"      // synthetic entity prefix
    property real homeLat: NaN
    property real homeLon: NaN
    property bool fast: false          // poll more often (popup open, driving, charging)

    readonly property string base: service === "tessie" ? "https://api.tessie.com" : "https://api.teslemetry.com"
    property string activeVin: ""
    property string displayName: ""
    property var raw: null             // last vehicle data
    property bool online: false
    property bool demoAsleep: false    // demo car asleep (hidden setting, for screenshots)

    signal snapshot(var entities, real asOf)
    signal failed(string message, bool fatal)
    signal connected()

    function start() {
        stop()
        if (!token) return
        if (service === "demo") { activeVin = "DEMO"; poll(); return }
        activeVin = vin
        if (activeVin) poll()
        else listVehicles()
    }
    function stop() {
        timer.stop()
        raw = null
        activeVin = ""
        notBefore = 0
        failDelay = 60000
    }

    // ---------------------------------------------------------------- HTTP
    function request(method, path, body, cb) {
        const x = new XMLHttpRequest()
        x.open(method, base + path)
        x.setRequestHeader("Authorization", "Bearer " + token)
        x.setRequestHeader("Accept", "application/json")
        if (body) x.setRequestHeader("Content-Type", "application/json")
        x.timeout = 100000
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return
            let data = null
            try { data = JSON.parse(x.responseText) } catch (e) {}
            retryAfterMs = parseRetryAfter(x.getResponseHeader("Retry-After"))
            cb(x.status, data)
        }
        x.send(body ? JSON.stringify(body) : null)
    }
    // Retry-After from the last response, in ms (seconds or an HTTP date), or 0.
    property real retryAfterMs: 0
    function parseRetryAfter(h) {
        if (!h) return 0
        const s = Number(h)
        if (!isNaN(s)) return Math.max(0, s * 1000)
        const d = Date.parse(h)
        return isNaN(d) ? 0 : Math.max(0, d - Date.now())
    }
    function httpError(status, data) {
        if (status === 0) return i18n("Can't reach %1", serviceName)
        if (status === 401) return i18n("%1 rejected the API token", serviceName)
        if (status === 402) return i18n("%1: out of credits", serviceName)
        if (status === 403) return i18n("%1: token lacks permission", serviceName)
        if (status === 429) return i18n("%1: rate limited, retrying", serviceName)
        const d = data && (data.error_description || data.error || data.message)
        return serviceName + ": " + (d || ("HTTP " + status))
    }
    // Tesla Fleet API request for this car; both Tessie and Teslemetry accept these.
    function fleet(method, sub, body, cb) {
        if (!activeVin) { cb(0, null); return }
        if (service === "demo") {
            const r = method === "GET" ? Demo.schedules() : Demo.command(sub.replace(/^\/command\//, ""), body, demoAsleep)
            Qt.callLater(() => cb(200, { response: method === "GET" ? r : { result: r[0], reason: r[1] } }))
            return
        }
        request(method, "/api/1/vehicles/" + activeVin + sub, body, cb)
    }
    readonly property string serviceName: service === "tessie" ? "Tessie" : service === "demo" ? "Demo" : "Teslemetry"

    function listVehicles() {
        const path = service === "tessie" ? "/vehicles" : "/api/1/vehicles"
        request("GET", path, null, (status, data) => {
            if (status !== 200 || !data) { failed(httpError(status, data), status === 401); if (status !== 401) retry(); return }
            const list = service === "tessie" ? (data.results || []) : (data.response || [])
            if (!list.length) { failed(i18n("No vehicles on this %1 account", serviceName), true); return }
            succeeded()
            activeVin = list[0].vin
            poll()
        })
    }

    // ---------------------------------------------------------------- polling
    Timer {
        id: timer
        repeat: false
        // No car yet means finding it failed: look it up again.
        onTriggered: rest.activeVin ? rest.poll() : rest.listVehicles()
    }
    // After a failed request, wait longer each time (1 min doubling up to 15
    // min) and never less than the server asked (Retry-After). refreshSoon
    // doesn't ask sooner than that either.
    property real failDelay: 60000
    property real notBefore: 0              // ms since epoch
    function retry() {
        const wait = Math.max(failDelay, retryAfterMs)
        failDelay = Math.min(failDelay * 2, 900000)
        notBefore = Date.now() + wait
        timer.interval = wait
        timer.restart()
    }
    function succeeded() { failDelay = 60000; notBefore = 0 }
    function schedule() {
        // Tessie serves its own cache and never wakes the car. Teslemetry's
        // vehicle_data with use_cache=true is free while its cache is fresh or
        // the car sleeps, so poll gently and faster only when it matters.
        const active = fast || (raw && raw.drive_state && /^[DRN]$/.test(raw.drive_state.shift_state || ""))
                       || (raw && raw.charge_state && raw.charge_state.charging_state === "Charging")
        timer.interval = active ? 60000 : (service === "tessie" ? 120000 : 300000)
        timer.restart()
    }
    function poll() {
        if (!activeVin) return
        if (service === "demo") {
            raw = Demo.vehicle(Date.now(), demoAsleep)
            online = !Demo.isAsleep(demoAsleep)
            displayName = raw.display_name
            connected()
            snapshot(translate(raw), dataTime(raw))
            schedule()
            return
        }
        const path = service === "tessie"
            ? "/" + activeVin + "/state?use_cache=true"
            : "/api/1/vehicles/" + activeVin + "/vehicle_data?use_cache=true&endpoints="
              + encodeURIComponent("charge_state;climate_state;closures_state;drive_state;gui_settings;location_data;vehicle_config;vehicle_state")
        request("GET", path, null, (status, data) => {
            if (status === 200 && data) {
                succeeded()
                const d = service === "tessie" ? data : data.response
                if (d) {
                    raw = d
                    online = service === "tessie" ? d.state === "online" : (d.state ? d.state === "online" : true)
                    displayName = d.display_name || (d.vehicle_state && d.vehicle_state.vehicle_name) || displayName
                    connected()
                    snapshot(translate(d), dataTime(d))
                }
                schedule()
            } else if (status === 408) {
                succeeded()
                // Teslemetry: asleep and nothing cached. Keep showing what we have.
                online = false
                if (raw) snapshot(translate(raw), dataTime(raw))
                else failed(i18n("Car is asleep; waiting for data"), false)
                schedule()
            } else {
                failed(httpError(status, data), status === 401 || status === 403)
                if (status !== 401) retry()
            }
        })
    }
    function refreshSoon() {
        if (!activeVin && service !== "demo") return    // still finding the car; its own retry runs
        const wait = Math.max(5000, notBefore - Date.now())
        if (timer.running && timer.interval <= wait) return
        timer.interval = wait
        timer.restart()
    }

    function dataTime(d) {
        const ts = (d.charge_state && d.charge_state.timestamp) || (d.vehicle_state && d.vehicle_state.timestamp)
            || (d.drive_state && d.drive_state.timestamp)
        return ts ? ts / 1000 : Date.now() / 1000
    }

    // ---------------------------------------------------------------- translation
    function translate(d) {
        const cs = d.charge_state || {}, cl = d.climate_state || {}, dr = d.drive_state || {}
        const vs = d.vehicle_state || {}, gui = d.gui_settings || {}
        const km = /km/i.test(gui.gui_distance_units || "")
        const fahrenheit = (gui.gui_temperature_units || "F") === "F"
        const bar = /bar/i.test(gui.gui_tirepressure_units || "")
        const dist = v => v === undefined || v === null ? null : (km ? v * 1.609344 : v)
        const temp = v => v === undefined || v === null ? null : (fahrenheit ? v * 9 / 5 + 32 : v)
        const tire = v => v === undefined || v === null ? null : (bar ? v : v * 14.5038)
        const dU = km ? "km" : "mi", sU = km ? "km/h" : "mph", tU = fahrenheit ? "°F" : "°C"
        const nowS = Date.now() / 1000
        const iso = min => min === undefined || min === null ? null : new Date((nowS + min * 60) * 1000).toISOString()
        const name = displayName || "Tesla"
        const hLat = service === "demo" ? Demo.HOME.lat : homeLat, hLon = service === "demo" ? Demo.HOME.lon : homeLon

        let e = {}
        const put = (domain, key, s, a) => {
            e[domain + "." + prefix + "_" + key] = { s: s === null || s === undefined ? "unknown" : s, a: a || {} }
        }
        const onoff = v => v === undefined || v === null ? null : (v ? "on" : "off")
        const num = (key, v, u, extra) => put("sensor", key, v === undefined || v === null ? null : v,
                                                Object.assign({ unit_of_measurement: u || "" }, extra || {}))

        // presence / status
        put("binary_sensor", "status", onoff(online))
        put("binary_sensor", "user_present", onoff(vs.is_user_present))
        put("binary_sensor", "preconditioning", onoff(cl.is_preconditioning))
        const plugged = cs.charging_state !== undefined && cs.charging_state !== "Disconnected"
        put("binary_sensor", "charge_cable", onoff(cs.charging_state === undefined ? undefined : plugged))
        const op = v => v === undefined || v === null ? null : (v !== 0 ? "on" : "off")
        put("binary_sensor", "front_driver_window", op(vs.fd_window))
        put("binary_sensor", "front_passenger_window", op(vs.fp_window))
        put("binary_sensor", "rear_driver_window", op(vs.rd_window))
        put("binary_sensor", "rear_passenger_window", op(vs.rp_window))
        put("binary_sensor", "front_driver_door", op(vs.df))
        put("binary_sensor", "rear_driver_door", op(vs.dr))
        put("binary_sensor", "front_passenger_door", op(vs.pf))
        put("binary_sensor", "rear_passenger_door", op(vs.pr))
        for (const t of [["front_left", "fl"], ["front_right", "fr"], ["rear_left", "rl"], ["rear_right", "rr"]]) {
            put("binary_sensor", "tire_pressure_warning_" + t[0], onoff(vs["tpms_soft_warning_" + t[1]] || vs["tpms_hard_warning_" + t[1]]))
            const p = tire(vs["tpms_pressure_" + t[1]])
            num("tire_pressure_" + t[0], p === null ? null : Math.round(p * (bar ? 100 : 1)) / (bar ? 100 : 1), bar ? "bar" : "psi")
        }

        // climate
        const kModes = ["off", "keep", "dog", "camp"]
        const lo = temp(cl.min_avail_temp !== undefined ? cl.min_avail_temp : 15)
        const hi = temp(cl.max_avail_temp !== undefined ? cl.max_avail_temp : 28)
        put("climate", "climate", cl.is_climate_on === undefined ? null : (cl.is_climate_on ? "heat_cool" : "off"), {
            temperature: cl.driver_temp_setting === undefined ? null : Math.round(temp(cl.driver_temp_setting) * 2) / 2,
            current_temperature: temp(cl.inside_temp),
            min_temp: lo, max_temp: hi,
            preset_mode: kModes[cl.climate_keeper_mode === undefined ? 0 : ({ off: 0, on: 1, dog: 2, camp: 3 })[cl.climate_keeper_mode] || 0],
            preset_modes: kModes
        })
        num("inside_temperature", temp(cl.inside_temp), tU)
        num("outside_temperature", temp(cl.outside_temp), tU)
        num("driver_temperature_setting", temp(cl.driver_temp_setting), tU)
        put("switch", "defrost", onoff(cl.defrost_mode !== undefined ? cl.defrost_mode > 0 : cl.is_front_defroster_on))
        const levels = ["off", "low", "medium", "high"]
        put("select", "seat_heater_front_left", cl.seat_heater_left === undefined ? null : levels[cl.seat_heater_left] || "off", { options: levels })
        put("select", "seat_heater_front_right", cl.seat_heater_right === undefined ? null : levels[cl.seat_heater_right] || "off", { options: levels })
        if (cl.steering_wheel_heat_level !== undefined) {
            const w = ["off", "low", "low", "high"]
            put("select", "steering_wheel_heater", w[cl.steering_wheel_heat_level] || "off", { options: ["off", "low", "high"] })
        }

        // body
        put("lock", "lock", vs.locked === undefined ? null : (vs.locked ? "locked" : "unlocked"))
        put("lock", "charge_cable_lock", cs.charge_port_latch === undefined ? null : (cs.charge_port_latch === "Engaged" ? "locked" : "unlocked"))
        const anyWin = ["fd_window", "fp_window", "rd_window", "rp_window"].some(k => vs[k] && vs[k] !== 0)
        put("cover", "windows", vs.fd_window === undefined ? null : (anyWin ? "open" : "closed"))
        put("cover", "charge_port_door", cs.charge_port_door_open === undefined ? null : (cs.charge_port_door_open ? "open" : "closed"))
        put("cover", "frunk", vs.ft === undefined ? null : (vs.ft !== 0 ? "open" : "closed"))
        put("cover", "trunk", vs.rt === undefined ? null : (vs.rt !== 0 ? "open" : "closed"))
        put("switch", "sentry_mode", onoff(vs.sentry_mode))
        for (const b of ["flash_lights", "honk_horn", "wake", "homelink"]) put("button", b, "unknown")
        const su = vs.software_update || {}
        put("update", "update", su.status ? "on" : "off", { installed_version: (vs.car_version || "").split(" ")[0], latest_version: su.version || (vs.car_version || "").split(" ")[0] })
        if (vs.odometer !== undefined) num("odometer", Math.round(dist(vs.odometer)), dU)

        // charging
        const cmap = { Charging: "charging", Complete: "complete", Disconnected: "disconnected", Stopped: "stopped", Starting: "starting", NoPower: "no_power" }
        put("sensor", "charging", cs.charging_state === undefined ? null : (cmap[cs.charging_state] || String(cs.charging_state).toLowerCase()))
        put("switch", "charge", onoff(cs.charging_state === undefined ? undefined : cs.charging_state === "Charging" || cs.charging_state === "Starting"))
        num("battery_level", cs.battery_level, "%", { friendly_name: name + " Battery level" })
        num("battery_range", dist(cs.battery_range), dU)
        put("number", "charge_limit", cs.charge_limit_soc === undefined ? null : cs.charge_limit_soc,
            { min: cs.charge_limit_soc_min || 50, max: cs.charge_limit_soc_max || 100, unit_of_measurement: "%" })
        put("number", "charge_current", cs.charge_current_request === undefined ? null : cs.charge_current_request, { unit_of_measurement: "A" })
        num("charge_energy_added", cs.charge_energy_added, "kWh")
        num("charger_power", cs.charger_power, "kW")
        num("charger_voltage", cs.charger_voltage, "V")
        num("charger_current", cs.charger_actual_current, "A")
        num("charge_rate", dist(cs.charge_rate), sU)
        put("sensor", "time_to_full_charge", cs.time_to_full_charge > 0 ? iso(cs.time_to_full_charge * 60) : null)
        put("sensor", "fast_charger_type", cs.fast_charger_type || null)

        // driving / navigation
        put("sensor", "shift_state", dr.shift_state ? String(dr.shift_state).toLowerCase() : "p")
        num("speed", dr.speed === undefined || dr.speed === null ? (dr.shift_state ? null : 0) : Math.round(dist(dr.speed)), sU)
        num("power", dr.power, "kW")
        const routing = dr.active_route_destination !== undefined && dr.active_route_destination !== null
        put("sensor", "destination", routing ? dr.active_route_destination : null)
        num("distance_to_arrival", routing ? dist(dr.active_route_miles_to_arrival) : null, dU)
        put("sensor", "time_to_arrival", routing ? iso(dr.active_route_minutes_to_arrival) : null)
        num("state_of_charge_at_arrival", routing ? dr.active_route_energy_at_arrival : null, "%")
        num("traffic_delay", routing ? dr.active_route_traffic_minutes_delay : null, "min")
        if (dr.latitude !== undefined && dr.latitude !== null) {
            const home = !isNaN(hLat) && distance(dr.latitude, dr.longitude, hLat, hLon) < 150
            put("device_tracker", "location", home ? "home" : "not_home", { latitude: dr.latitude, longitude: dr.longitude })
        }
        if (routing && dr.active_route_latitude !== undefined)
            put("device_tracker", "route", "not_home", { latitude: dr.active_route_latitude, longitude: dr.active_route_longitude })
        if (!isNaN(hLat)) e["zone.home"] = { s: "0", a: { latitude: hLat, longitude: hLon } }
        return e
    }
    function distance(la1, lo1, la2, lo2) {
        const R = 6371000, toR = Math.PI / 180
        const dLat = (la2 - la1) * toR, dLon = (lo2 - lo1) * toR
        const a = Math.sin(dLat / 2) ** 2 + Math.cos(la1 * toR) * Math.cos(la2 * toR) * Math.sin(dLon / 2) ** 2
        return 2 * R * Math.asin(Math.sqrt(a))
    }

    // ---------------------------------------------------------------- commands
    // Translate an HA-style service call into [tessieCommand, teslemetryCommand, body].
    function translateCommand(domain, svc, key, data) {
        const gui = (raw && raw.gui_settings) || {}
        const toC = t => (gui.gui_temperature_units || "F") === "F" ? (t - 32) * 5 / 9 : t
        const lat = raw && raw.drive_state ? raw.drive_state.latitude : undefined
        const lon = raw && raw.drive_state ? raw.drive_state.longitude : undefined
        const k = domain + "." + key + "." + svc
        switch (k) {
        case "lock.lock.lock": return ["lock", "door_lock", null]
        case "lock.lock.unlock": return ["unlock", "door_unlock", null]
        case "climate.climate.turn_on": return ["start_climate", "auto_conditioning_start", null]
        case "climate.climate.turn_off": return ["stop_climate", "auto_conditioning_stop", null]
        case "climate.climate.set_temperature": {
            const c = Math.round(toC(data.temperature) * 2) / 2
            return ["set_temperatures?temperature=" + c, "set_temps", { driver_temp: c, passenger_temp: c }]
        }
        case "climate.climate.set_preset_mode": {
            const m = { off: 0, keep: 1, dog: 2, camp: 3 }[data.preset_mode] || 0
            return ["set_climate_keeper_mode?mode=" + m, "set_climate_keeper_mode", { climate_keeper_mode: m }]
        }
        case "switch.defrost.turn_on": return ["start_max_defrost", "set_preconditioning_max", { on: true, manual_override: true }]
        case "switch.defrost.turn_off": return ["stop_max_defrost", "set_preconditioning_max", { on: false, manual_override: true }]
        case "switch.sentry_mode.turn_on": return ["enable_sentry", "set_sentry_mode", { on: true }]
        case "switch.sentry_mode.turn_off": return ["disable_sentry", "set_sentry_mode", { on: false }]
        case "switch.charge.turn_on": return ["start_charging", "charge_start", null]
        case "switch.charge.turn_off": return ["stop_charging", "charge_stop", null]
        case "number.charge_limit.set_value": return ["set_charge_limit?percent=" + Math.round(data.value), "set_charge_limit", { percent: Math.round(data.value) }]
        case "cover.charge_port_door.open_cover": return ["open_charge_port", "charge_port_door_open", null]
        case "cover.charge_port_door.close_cover": return ["close_charge_port", "charge_port_door_close", null]
        case "cover.frunk.open_cover": return ["activate_front_trunk", "actuate_trunk", { which_trunk: "front" }]
        case "cover.trunk.open_cover": return ["activate_rear_trunk", "actuate_trunk", { which_trunk: "rear" }]
        case "cover.trunk.close_cover": return ["activate_rear_trunk", "actuate_trunk", { which_trunk: "rear" }]
        case "cover.windows.open_cover": return ["vent_windows", "window_control", { command: "vent", lat: lat, lon: lon }]
        case "cover.windows.close_cover": return ["close_windows", "window_control", { command: "close", lat: lat, lon: lon }]
        case "button.flash_lights.press": return ["flash", "flash_lights", null]
        case "button.honk_horn.press": return ["honk", "honk_horn", null]
        case "button.homelink.press": return ["trigger_homelink", "trigger_homelink", { lat: lat, lon: lon }]
        case "button.wake.press": return ["@wake", "@wake", null]
        }
        if (domain === "select" && svc === "select_option") {
            const lvl = { off: 0, low: 1, medium: 2, high: 3 }[data.option] || 0
            if (key === "steering_wheel_heater")
                return [lvl ? "start_steering_wheel_heater" : "stop_steering_wheel_heater",
                        "remote_steering_wheel_heat_level_request", { level: lvl === 3 ? 3 : lvl ? 1 : 0 }]
            const seat = { seat_heater_front_left: ["front_left", 0], seat_heater_front_right: ["front_right", 1] }[key]
            if (seat) return ["set_seat_heat?seat=" + seat[0] + "&level=" + lvl, "remote_seat_heater_request", { heater: seat[1], level: lvl }]
        }
        return null
    }

    function command(domain, svc, key, data, done) {
        const c = translateCommand(domain, svc, key, data || {})
        if (!c) { done(false, i18n("Not supported by %1", serviceName)); return }
        if (service === "demo") {
            const r = Demo.command(c[1], c[2], demoAsleep)
            Qt.callLater(() => { if (r[0]) poll(); done(r[0], r[1]) })
            return
        }
        const finish = (status, d) => {
            const okResult = service === "tessie"
                ? status === 200 && d && d.result !== false
                : status === 200 && d && (!d.response || d.response.result !== false)
            const reason = d && (d.response && d.response.reason || d.error_description || d.error || d.message)
            done(okResult, okResult ? "" : (reason || httpError(status, d)))
            if (okResult) refreshSoon()
        }
        if (service === "tessie") {
            const path = c[0] === "@wake" ? "/" + activeVin + "/wake"
                : "/" + activeVin + "/command/" + c[0] + (c[0].indexOf("?") >= 0 ? "&" : "?") + "wait_for_completion=true"
            request("GET", path, null, finish)     // as tessie_api (used by HA) does
        } else {
            const path = c[1] === "@wake" ? "/api/1/vehicles/" + activeVin + "/wake_up"
                : "/api/1/vehicles/" + activeVin + "/command/" + c[1]
            request("POST", path, c[2] || {}, finish)
        }
    }
}
