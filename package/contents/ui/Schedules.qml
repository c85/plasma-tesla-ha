import QtQuick

// Charging and departure (preconditioning) schedules, in one model whatever the
// data source:
//   - Tessie / Teslemetry: the car's own schedules (the same ones the Tesla app
//     shows), read and written through the Tesla Fleet API format both services offer.
//   - Home Assistant: the HA Tesla integrations can't reach the car's schedules,
//     so each schedule is an HA automation the widget creates, keeps its settings
//     in (variables.tesla_status) and reads back. Only automations whose id starts
//     with "tesla_status_" are ever touched.
//
// Item: {id, kind: "charge"|"precondition", name, enabled, days (bitmask, Sunday = 1),
//        start, end (minutes after midnight or null; charge), time (minutes; precondition),
//        lead (warm-up minutes, HA), temp (HA, optional), homeOnly (HA),
//        oneTime, lat, lon (car schedules)}
Item {
    id: sched

    // set by main.qml
    property var host: null            // the PlasmoidItem (root)
    property var rest: null            // RestBackend

    property var charge: []
    property var precondition: []
    property bool loading: false
    property bool loaded: false
    property string error: ""
    property string busyId: ""
    readonly property bool isHA: host ? host.isHA : true
    readonly property int maxPerKind: 10

    // ---------------------------------------------------------------- helpers
    readonly property var dayKeys: ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    readonly property var dayNames: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    function daysList(bits) { let o = []; for (let i = 0; i < 7; i++) if (bits & (1 << i)) o.push(i); return o }
    function shiftDays(bits, by) {
        let o = 0
        for (const i of daysList(bits)) o |= 1 << ((i + by + 7) % 7)
        return o
    }
    function hhmmss(min) {
        const m = ((Math.round(min) % 1440) + 1440) % 1440
        return String(Math.floor(m / 60)).padStart(2, "0") + ":" + String(m % 60).padStart(2, "0") + ":00"
    }
    function blank(kind) {
        return kind === "charge"
            ? { id: null, kind: "charge", name: i18n("Charging"), enabled: true, days: 127, start: 23 * 60, end: 6 * 60,
                homeOnly: true, oneTime: false, lat: NaN, lon: NaN }
            : { id: null, kind: "precondition", name: i18n("Departure"), enabled: true, days: 62, time: 7 * 60 + 30,
                lead: 20, temp: NaN, homeOnly: false, oneTime: false, lat: NaN, lon: NaN }
    }

    function refresh() {
        if (!host || host.connState !== "live") return
        error = ""
        loading = true
        if (isHA) haList()
        else cloudList()
    }
    function clear() { charge = []; precondition = []; loaded = false; error = "" }

    // ================================================================ Home Assistant
    function haRequest(method, path, body, cb) {
        const x = new XMLHttpRequest()
        x.open(method, host.haUrl + path)
        x.setRequestHeader("Authorization", "Bearer " + host.token)
        if (body) x.setRequestHeader("Content-Type", "application/json")
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE) return
            let d = null
            try { d = JSON.parse(x.responseText) } catch (e) {}
            cb(x.status, d)
        }
        x.send(body ? JSON.stringify(body) : null)
    }
    function haError(status, d) {
        if (status === 401 || status === 403) return i18n("Home Assistant refused: the token's user must be an administrator to manage automations.")
        if (status === 0) return i18n("Can't reach Home Assistant")
        return i18n("Home Assistant error: %1", (d && d.message) || ("HTTP " + status))
    }
    readonly property string haIdPrefix: "tesla_status_" + (host ? host.prefix : "") + "_"

    function haList() {
        haRequest("GET", "/api/states", null, (status, states) => {
            if (status !== 200 || !states) { loading = false; error = haError(status, states); return }
            const autos = states.filter(e => e.entity_id.startsWith("automation.") && e.attributes
                                             && String(e.attributes.id || "").startsWith(haIdPrefix))
            if (!autos.length) { finish([]); return }
            let items = [], left = autos.length
            for (const a of autos) {
                haRequest("GET", "/api/config/automation/config/" + encodeURIComponent(a.attributes.id), null, (st2, cfg) => {
                    const meta = cfg && cfg.variables && cfg.variables.tesla_status
                    if (st2 === 200 && meta) {
                        let it = Object.assign(blank(meta.kind), meta)
                        it.id = a.attributes.id
                        it.entityId = a.entity_id
                        it.enabled = a.state === "on"
                        if (it.temp === null || it.temp === undefined) it.temp = NaN
                        items.push(it)
                    }
                    if (--left === 0) finish(items)
                })
            }
        })
    }

    function haConfig(s) {
        const P = host.prefix
        const chargeSwitch = host.eid("switch", "charge"), climate = host.eid("climate", "climate")
        const days = d => daysList(d).map(i => dayKeys[i])
        const atHome = { condition: "state", entity_id: host.eid("device_tracker", "location"), state: "home" }
        const branch = (id, d, extra, seq) => ({
            conditions: [{ condition: "trigger", id: id }, { condition: "time", weekday: days(d) }].concat(extra),
            sequence: seq
        })
        let triggers = [], choose = []
        if (s.kind === "charge") {
            if (s.start !== null) {
                triggers.push({ trigger: "time", at: hhmmss(s.start), id: "start" })
                choose.push(branch("start", s.days, s.homeOnly ? [atHome] : [],
                    [{ action: "switch.turn_on", target: { entity_id: chargeSwitch }, continue_on_error: true }]))
            }
            if (s.end !== null) {
                // An overnight window ends on the following day.
                const endDays = s.start !== null && s.end <= s.start ? shiftDays(s.days, 1) : s.days
                triggers.push({ trigger: "time", at: hhmmss(s.end), id: "end" })
                choose.push(branch("end", endDays, s.homeOnly ? [atHome] : [],
                    [{ action: "switch.turn_off", target: { entity_id: chargeSwitch }, continue_on_error: true }]))
            }
        } else {
            // Start climate `lead` minutes before departure; switch it off again
            // 30 minutes after departure unless the car is being driven.
            const startMin = s.time - s.lead
            const startDays = startMin < 0 ? shiftDays(s.days, -1) : s.days
            const stopMin = s.time + 30
            const stopDays = stopMin >= 1440 ? shiftDays(s.days, 1) : s.days
            let seq = []
            if (!isNaN(s.temp)) seq.push({ action: "climate.set_temperature", target: { entity_id: climate },
                                           data: { temperature: s.temp }, continue_on_error: true })
            seq.push({ action: "climate.turn_on", target: { entity_id: climate }, continue_on_error: true })
            triggers.push({ trigger: "time", at: hhmmss(startMin), id: "start" })
            triggers.push({ trigger: "time", at: hhmmss(stopMin), id: "stop" })
            choose.push(branch("start", startDays, s.homeOnly ? [atHome] : [], seq))
            choose.push(branch("stop", stopDays,
                [{ condition: "not", conditions: [{ condition: "state", entity_id: host.eid("sensor", "shift_state"), state: ["d", "r", "n"] }] }],
                [{ action: "climate.turn_off", target: { entity_id: climate }, continue_on_error: true }]))
        }
        const meta = { kind: s.kind, name: s.name, days: s.days, homeOnly: !!s.homeOnly }
        if (s.kind === "charge") { meta.start = s.start; meta.end = s.end }
        else { meta.time = s.time; meta.lead = s.lead; meta.temp = isNaN(s.temp) ? null : s.temp }
        return {
            alias: "Tesla Status · " + (s.kind === "charge" ? "Charging" : "Departure") + " · " + s.name,
            description: "Created by the Tesla Status Plasma widget for " + P + ". Edit it from the widget's Schedule tab.",
            mode: "single",
            initial_state: !!s.enabled,
            variables: { tesla_status: meta },
            triggers: triggers,
            conditions: [],
            actions: [{ choose: choose }]
        }
    }
    function haSave(s, done) {
        const id = s.id || (haIdPrefix + s.kind + "_" + Date.now())
        haRequest("POST", "/api/config/automation/config/" + encodeURIComponent(id), haConfig(s), (status, d) => {
            if (status !== 200) { done(false, haError(status, d)); return }
            // HA reloads the automation on save; initial_state applies the on/off.
            done(true, "")
            reloadSoon.restart()
        })
    }
    function haRemove(s, done) {
        haRequest("DELETE", "/api/config/automation/config/" + encodeURIComponent(s.id), null, (status, d) => {
            if (status !== 200) { done(false, haError(status, d)); return }
            done(true, "")
            reloadSoon.restart()
        })
    }
    // Re-saving reloads the automation with initial_state = on/off, which both
    // switches it now and keeps that choice across HA restarts.
    function haSetEnabled(s, on, done) { haSave(Object.assign({}, s, { enabled: on }), done) }
    Timer { id: reloadSoon; interval: 1200; onTriggered: sched.refresh() }

    // ================================================================ car (Tessie / Teslemetry)
    function cloudList() {
        rest.fleet("GET", "/vehicle_data?endpoints=" + encodeURIComponent("charge_schedule_data;preconditioning_schedule_data") + "&use_cache=true",
                   null, (status, d) => {
            if (status === 408) { loading = false; error = i18n("The car is asleep. Wake it to load its schedules."); return }
            if (status !== 200 || !d || !d.response) { loading = false; error = rest.httpError(status, d); return }
            const r = d.response, out = []
            for (const c of ((r.charge_schedule_data || {}).charge_schedules || []))
                out.push({ id: c.id, kind: "charge", name: c.name || i18n("Charging"), enabled: !!c.enabled, days: c.days_of_week || 0,
                           start: c.start_enabled ? c.start_time : null, end: c.end_enabled ? c.end_time : null,
                           oneTime: !!c.one_time, lat: c.latitude, lon: c.longitude })
            for (const p of ((r.preconditioning_schedule_data || {}).precondition_schedules || []))
                out.push({ id: p.id, kind: "precondition", name: p.name || i18n("Departure"), enabled: !!p.enabled, days: p.days_of_week || 0,
                           time: p.precondition_time, oneTime: !!p.one_time, lat: p.latitude, lon: p.longitude })
            finish(out)
        })
    }
    function teslaDays(bits) {
        if ((bits & 127) === 127) return "All"
        return daysList(bits).map(i => dayNames[i]).join(",")
    }
    function cloudSave(s, done) {
        // A schedule applies at a location; new ones use where the car is now.
        let lat = s.lat, lon = s.lon
        if (s.id === null || isNaN(lat)) { lat = host.lat; lon = host.lon }
        if (isNaN(lat)) { done(false, i18n("The car's location is unknown, so the schedule can't be placed.")); return }
        let body = { name: s.name, days_of_week: teslaDays(s.days), enabled: !!s.enabled, lat: lat, lon: lon, one_time: !!s.oneTime }
        if (s.id !== null) body.id = s.id
        let cmd
        if (s.kind === "charge") {
            cmd = "add_charge_schedule"
            body.start_enabled = s.start !== null
            body.end_enabled = s.end !== null
            if (s.start !== null) body.start_time = s.start
            if (s.end !== null) body.end_time = s.end
        } else {
            cmd = "add_precondition_schedule"
            body.precondition_time = s.time
        }
        cloudCommand(cmd, body, done)
    }
    function cloudRemove(s, done) {
        cloudCommand(s.kind === "charge" ? "remove_charge_schedule" : "remove_precondition_schedule", { id: s.id }, done)
    }
    function cloudCommand(cmd, body, done) {
        rest.fleet("POST", "/command/" + cmd, body, (status, d) => {
            const ok = status === 200 && d && (!d.response || d.response.result !== false)
            done(ok, ok ? "" : ((d && d.response && d.response.reason) || rest.httpError(status, d)))
            if (ok) reloadSoon.restart()
        })
    }

    // ================================================================ public API
    function finish(items) {
        const byStart = (a, b) => (a.kind === "charge" ? (a.start !== null ? a.start : a.end) : a.time)
                                - (b.kind === "charge" ? (b.start !== null ? b.start : b.end) : b.time)
        charge = items.filter(i => i.kind === "charge").sort(byStart)
        precondition = items.filter(i => i.kind === "precondition").sort(byStart)
        loading = false
        loaded = true
    }
    function run(s, fn, cb) {
        busyId = s.id === null ? "new" : String(s.id)
        error = ""
        fn((ok, message) => {
            busyId = ""
            if (!ok) error = message
            if (cb) cb(ok)
        })
    }
    function save(s, cb) { run(s, done => isHA ? haSave(s, done) : cloudSave(s, done), cb) }
    function remove(s, cb) { run(s, done => isHA ? haRemove(s, done) : cloudRemove(s, done), cb) }
    function setEnabled(s, on) {
        run(s, done => isHA ? haSetEnabled(s, on, done) : cloudSave(Object.assign({}, s, { enabled: on }), done))
    }
}
