import Foundation
import Observation

/// One charging window or departure (preconditioning) time.
struct Schedule: Equatable {
    enum Kind: String { case charge, precondition }
    var id: String?             // nil = not saved yet. HA: automation id. Car: schedule id.
    var kind: Kind
    var name: String
    var enabled = true
    var days = 127              // bitmask, Sunday = 1
    var start: Int?             // minutes after midnight (charge)
    var end: Int?
    var time = 450              // ready-by time (precondition)
    var lead = 20               // warm-up minutes (HA)
    var temp: Double?           // HA, optional
    var homeOnly = false        // HA
    var oneTime = false         // car schedules
    var lat: Double?
    var lon: Double?

    static func blank(_ kind: Kind) -> Schedule {
        kind == .charge
            ? Schedule(kind: .charge, name: "Charging", days: 127, start: 23 * 60, end: 6 * 60, homeOnly: true)
            : Schedule(kind: .precondition, name: "Departure", days: 62, time: 7 * 60 + 30)
    }
    var sortKey: Int { kind == .charge ? (start ?? end ?? 0) : time }
}

/// Charging and departure schedules, one model whatever the data source:
///  - Tessie / Teslemetry: the car's own schedules (the ones the Tesla app shows).
///  - Home Assistant: the HA Tesla integrations can't reach the car's schedules,
///    so each one is an HA automation the app creates and reads back. Same
///    format as the Plasma widget, so both see the same schedules. Only
///    automations whose id starts with "tesla_status_" are ever touched.
@MainActor @Observable
final class Schedules {
    @ObservationIgnored private unowned let store: Store
    var charge: [Schedule] = []
    var precondition: [Schedule] = []
    var loading = false
    var loaded = false
    var error = ""
    var busyId = ""
    let maxPerKind = 10

    init(store: Store) { self.store = store }

    nonisolated static let dayKeys = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    nonisolated static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    nonisolated static func daysList(_ bits: Int) -> [Int] { (0..<7).filter { bits & (1 << $0) != 0 } }
    nonisolated static func shiftDays(_ bits: Int, _ by: Int) -> Int {
        daysList(bits).reduce(0) { $0 | (1 << (($1 + by + 7) % 7)) }
    }
    nonisolated static func hhmmss(_ min: Int) -> String {
        let m = ((min % 1440) + 1440) % 1440
        return String(format: "%02d:%02d:00", m / 60, m % 60)
    }

    func refresh() {
        guard store.connState == "live" else { return }
        error = ""
        loading = true
        Task { [weak self] in
            guard let self else { return }
            if self.store.isHA { await self.haList() } else { await self.cloudList() }
        }
    }
    func clear() { charge = []; precondition = []; loaded = false; error = "" }

    private func finish(_ items: [Schedule]) {
        charge = items.filter { $0.kind == .charge }.sorted { $0.sortKey < $1.sortKey }
        precondition = items.filter { $0.kind == .precondition }.sorted { $0.sortKey < $1.sortKey }
        loading = false
        loaded = true
    }
    private func reloadSoon() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self?.refresh()
        }
    }

    // MARK: Home Assistant

    private func haRequest(_ method: String, _ path: String, _ body: JSONObject? = nil) async -> (Int, Any?) {
        await HTTP.send(store.haUrl + path, method: method, token: store.token, body: body, timeout: 30)
    }
    private func haError(_ status: Int, _ d: Any?) -> String {
        if status == 401 || status == 403 { return "Home Assistant refused: the token's user must be an administrator to manage automations." }
        if status == 0 { return "Can't reach Home Assistant" }
        return "Home Assistant error: " + ((d as? JSONObject)?.str("message") ?? "HTTP \(status)")
    }
    private var haIdPrefix: String { "tesla_status_\(store.prefix)_" }

    private func haList() async {
        let (status, states) = await haRequest("GET", "/api/states")
        guard status == 200, let list = states as? [JSONObject] else {
            loading = false
            error = haError(status, states)
            return
        }
        let autos = list.filter {
            ($0.str("entity_id") ?? "").hasPrefix("automation.") && ($0.obj("attributes").str("id") ?? "").hasPrefix(haIdPrefix)
        }
        var items: [Schedule] = []
        for a in autos {
            guard let id = a.obj("attributes").str("id") else { continue }
            let (st, cfg) = await haRequest("GET", "/api/config/automation/config/" + urlEncode(id))
            guard st == 200, let meta = (cfg as? JSONObject)?.obj("variables").obj("tesla_status"), !meta.isEmpty else { continue }
            var it = Schedule.blank(meta.str("kind") == "precondition" ? .precondition : .charge)
            it.id = id
            it.enabled = a.str("state") == "on"
            if let v = meta.str("name") { it.name = v }
            if let v = meta.num("days") { it.days = Int(v) }
            it.homeOnly = meta.bool("homeOnly") ?? false
            if it.kind == .charge {
                it.start = meta.num("start").map { Int($0) }
                it.end = meta.num("end").map { Int($0) }
            } else {
                if let v = meta.num("time") { it.time = Int(v) }
                if let v = meta.num("lead") { it.lead = Int(v) }
                it.temp = meta.num("temp")
            }
            items.append(it)
        }
        finish(items)
    }

    func haConfig(_ s: Schedule) -> JSONObject {
        let chargeSwitch = store.eid("switch", "charge"), climate = store.eid("climate", "climate")
        func days(_ d: Int) -> [String] { Schedules.daysList(d).map { Schedules.dayKeys[$0] } }
        let atHome: JSONObject = ["condition": "state", "entity_id": store.eid("device_tracker", "location"), "state": "home"]
        func branch(_ id: String, _ d: Int, _ extra: [JSONObject], _ seq: [JSONObject]) -> JSONObject {
            ["conditions": [["condition": "trigger", "id": id] as JSONObject, ["condition": "time", "weekday": days(d)] as JSONObject] + extra,
             "sequence": seq]
        }
        var triggers: [JSONObject] = [], choose: [JSONObject] = []
        let home = s.homeOnly ? [atHome] : []
        if s.kind == .charge {
            if let start = s.start {
                triggers.append(["trigger": "time", "at": Schedules.hhmmss(start), "id": "start"])
                choose.append(branch("start", s.days, home,
                    [["action": "switch.turn_on", "target": ["entity_id": chargeSwitch], "continue_on_error": true]]))
            }
            if let end = s.end {
                // An overnight window ends on the following day.
                let endDays = s.start != nil && end <= s.start! ? Schedules.shiftDays(s.days, 1) : s.days
                triggers.append(["trigger": "time", "at": Schedules.hhmmss(end), "id": "end"])
                choose.append(branch("end", endDays, home,
                    [["action": "switch.turn_off", "target": ["entity_id": chargeSwitch], "continue_on_error": true]]))
            }
        } else {
            // Start climate `lead` minutes before departure; switch it off again
            // 30 minutes after departure unless the car is being driven.
            let startMin = s.time - s.lead
            let startDays = startMin < 0 ? Schedules.shiftDays(s.days, -1) : s.days
            let stopMin = s.time + 30
            let stopDays = stopMin >= 1440 ? Schedules.shiftDays(s.days, 1) : s.days
            var seq: [JSONObject] = []
            if let t = s.temp {
                seq.append(["action": "climate.set_temperature", "target": ["entity_id": climate],
                            "data": ["temperature": t], "continue_on_error": true])
            }
            seq.append(["action": "climate.turn_on", "target": ["entity_id": climate], "continue_on_error": true])
            triggers.append(["trigger": "time", "at": Schedules.hhmmss(startMin), "id": "start"])
            triggers.append(["trigger": "time", "at": Schedules.hhmmss(stopMin), "id": "stop"])
            choose.append(branch("start", startDays, home, seq))
            let notDriving: JSONObject = ["condition": "not", "conditions": [
                ["condition": "state", "entity_id": store.eid("sensor", "shift_state"), "state": ["d", "r", "n"]] as JSONObject]]
            choose.append(branch("stop", stopDays, [notDriving],
                [["action": "climate.turn_off", "target": ["entity_id": climate], "continue_on_error": true]]))
        }
        var meta: JSONObject = ["kind": s.kind.rawValue, "name": s.name, "days": s.days, "homeOnly": s.homeOnly]
        if s.kind == .charge {
            meta["start"] = s.start.map { $0 as Any } ?? NSNull()
            meta["end"] = s.end.map { $0 as Any } ?? NSNull()
        } else {
            meta["time"] = s.time
            meta["lead"] = s.lead
            meta["temp"] = s.temp.map { $0 as Any } ?? NSNull()
        }
        return [
            "alias": "Tesla Status · " + (s.kind == .charge ? "Charging" : "Departure") + " · " + s.name,
            "description": "Created by Tesla Status for \(store.prefix). Edit it from the Schedule tab of the Tesla Status widget or Mac app.",
            "mode": "single",
            "initial_state": s.enabled,
            "variables": ["tesla_status": meta],
            "triggers": triggers,
            "conditions": [] as [Any],
            "actions": [["choose": choose]],
        ]
    }

    /// Saving reloads the automation; initial_state applies the on/off now and
    /// keeps it across HA restarts.
    private func haSave(_ s: Schedule) async -> (Bool, String) {
        let id = s.id ?? "\(haIdPrefix)\(s.kind.rawValue)_\(Int(Date().timeIntervalSince1970 * 1000))"
        let (status, d) = await haRequest("POST", "/api/config/automation/config/" + urlEncode(id), haConfig(s))
        return status == 200 ? (true, "") : (false, haError(status, d))
    }
    private func haRemove(_ s: Schedule) async -> (Bool, String) {
        guard let id = s.id else { return (true, "") }
        let (status, d) = await haRequest("DELETE", "/api/config/automation/config/" + urlEncode(id))
        return status == 200 ? (true, "") : (false, haError(status, d))
    }

    // MARK: car (Tessie / Teslemetry)

    private func cloudList() async {
        let ep = urlEncode("charge_schedule_data;preconditioning_schedule_data")
        let (status, d) = await store.cloud.fleet("GET", "/vehicle_data?endpoints=\(ep)&use_cache=true")
        if status == 408 { loading = false; error = "The car is asleep. Wake it to load its schedules."; return }
        guard status == 200, let r = (d as? JSONObject)?["response"] as? JSONObject else {
            loading = false
            error = store.cloud.httpError(status, d)
            return
        }
        finish(Schedules.parseCloud(r))
    }

    /// The car's charge and preconditioning schedules, from vehicle_data.
    nonisolated static func parseCloud(_ r: JSONObject) -> [Schedule] {
        var out: [Schedule] = []
        for c in r.obj("charge_schedule_data")["charge_schedules"] as? [JSONObject] ?? [] {
            var s = Schedule(kind: .charge, name: c.str("name").flatMap { $0.isEmpty ? nil : $0 } ?? "Charging")
            s.id = c.num("id").map { numStr($0) } ?? c.str("id")
            s.enabled = c.bool("enabled") ?? false
            s.days = Int(c.num("days_of_week") ?? 0)
            s.start = (c.bool("start_enabled") ?? false) ? c.num("start_time").map { Int($0) } : nil
            s.end = (c.bool("end_enabled") ?? false) ? c.num("end_time").map { Int($0) } : nil
            s.oneTime = c.bool("one_time") ?? false
            s.lat = c.num("latitude"); s.lon = c.num("longitude")
            out.append(s)
        }
        for p in r.obj("preconditioning_schedule_data")["precondition_schedules"] as? [JSONObject] ?? [] {
            var s = Schedule(kind: .precondition, name: p.str("name").flatMap { $0.isEmpty ? nil : $0 } ?? "Departure")
            s.id = p.num("id").map { numStr($0) } ?? p.str("id")
            s.enabled = p.bool("enabled") ?? false
            s.days = Int(p.num("days_of_week") ?? 0)
            s.time = Int(p.num("precondition_time") ?? 0)
            s.oneTime = p.bool("one_time") ?? false
            s.lat = p.num("latitude"); s.lon = p.num("longitude")
            out.append(s)
        }
        return out
    }

    nonisolated static func teslaDays(_ bits: Int) -> String {
        if bits & 127 == 127 { return "All" }
        return daysList(bits).map { dayNames[$0] }.joined(separator: ",")
    }
    private static func idValue(_ id: String) -> Any { Int(id).map { $0 as Any } ?? id }

    private func cloudSave(_ s: Schedule) async -> (Bool, String) {
        // A schedule applies at a location; new ones use where the car is now.
        var lat = s.lat, lon = s.lon
        if s.id == nil || lat == nil {
            lat = store.lat.isNaN ? nil : store.lat
            lon = store.lon.isNaN ? nil : store.lon
        }
        guard let la = lat, let lo = lon else { return (false, "The car's location is unknown, so the schedule can't be placed.") }
        var body: JSONObject = ["name": s.name, "days_of_week": Schedules.teslaDays(s.days), "enabled": s.enabled,
                                "lat": la, "lon": lo, "one_time": s.oneTime]
        if let id = s.id { body["id"] = Schedules.idValue(id) }
        let cmd: String
        if s.kind == .charge {
            cmd = "add_charge_schedule"
            body["start_enabled"] = s.start != nil
            body["end_enabled"] = s.end != nil
            if let v = s.start { body["start_time"] = v }
            if let v = s.end { body["end_time"] = v }
        } else {
            cmd = "add_precondition_schedule"
            body["precondition_time"] = s.time
        }
        return await cloudCommand(cmd, body)
    }
    private func cloudRemove(_ s: Schedule) async -> (Bool, String) {
        guard let id = s.id else { return (true, "") }
        return await cloudCommand(s.kind == .charge ? "remove_charge_schedule" : "remove_precondition_schedule", ["id": Schedules.idValue(id)])
    }
    private func cloudCommand(_ cmd: String, _ body: JSONObject) async -> (Bool, String) {
        let (status, d) = await store.cloud.fleet("POST", "/command/" + cmd, body)
        let obj = d as? JSONObject ?? [:]
        let resp = obj["response"] as? JSONObject
        let ok = status == 200 && !obj.isEmpty && resp?.bool("result") != false
        return ok ? (true, "") : (false, resp?.str("reason") ?? store.cloud.httpError(status, d))
    }

    // MARK: public

    private func run(_ s: Schedule, _ op: @escaping () async -> (Bool, String)) async -> Bool {
        busyId = s.id ?? "new"
        error = ""
        let (ok, msg) = await op()
        busyId = ""
        if ok { reloadSoon() } else { error = msg }
        return ok
    }
    func save(_ s: Schedule) async -> Bool {
        await run(s) { [unowned self] in
            if self.store.isHA { return await self.haSave(s) }
            return await self.cloudSave(s)
        }
    }
    func remove(_ s: Schedule) async -> Bool {
        await run(s) { [unowned self] in
            if self.store.isHA { return await self.haRemove(s) }
            return await self.cloudRemove(s)
        }
    }
    func setEnabled(_ s: Schedule, _ on: Bool) {
        var copy = s
        copy.enabled = on
        Task { _ = await save(copy) }
    }
}
