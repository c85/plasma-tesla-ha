import SwiftUI

struct OverviewTab: View {
    @Environment(Store.self) var s

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    BatteryRing(level: s.battery.isNaN ? 0 : s.battery, limit: s.chargeLimit, charging: s.charging)
                    VStack(spacing: 0) {
                        Text(s.battery.isNaN ? "–" : "\(Int(s.battery.rounded()))%")
                            .font(.system(size: 26, weight: .semibold))
                        Text(s.fmtRange).foregroundStyle(.secondary)
                        if !s.chargeLimit.isNaN {
                            Text("limit \(Int(s.chargeLimit.rounded()))%").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                .frame(width: 140, height: 140)
                CarPicture()
            }
            .opacity(s.stale ? 0.7 : 1)

            if !s.warnings.isEmpty {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(s.warnings.joined(separator: " · ")).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if s.hotCabin {
                        Button("Cool it down") { s.climateOnNow() }.buttonStyle(SoftButtonStyle())
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.14)))
            }

            if s.pluggedIn { ChargingCard() }
            if s.driving || s.ok(s.sv("sensor", "time_to_arrival")) { DrivingCard() }

            HStack {
                StatLabel(label: "Inside", value: fmt(s.insideTemp, 0, s.tempUnit))
                StatLabel(label: "Outside", value: fmt(s.num("sensor", "outside_temperature"), 0, s.tempUnit))
                StatLabel(label: "Climate", value: climateText)
                if s.ok(s.sv("sensor", "odometer")) {
                    StatLabel(label: "Odometer", value: s.num("sensor", "odometer").formatted(.number.precision(.fractionLength(0)))
                              + " " + s.unit("sensor", "odometer"))
                } else {
                    StatLabel(label: "Sentry", value: s.sentry ? "On" : "Off")
                }
            }
            .opacity(s.stale ? 0.7 : 1)

            Actions()
        }
    }

    private var climateText: String {
        if !s.climateOn { return "Off" }
        return (s.climatePreset != "off" ? cap(s.climatePreset) + " · " : "") + fmt(s.targetTemp, 0) + "°"
    }
}

/// Tesla's configurator render when option codes are set, else a tinted car symbol.
private struct CarPicture: View {
    @Environment(Store.self) var s

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .top) {
                Group {
                    if let img = s.carImage {
                        Image(nsImage: img).resizable().scaledToFit()
                    } else {
                        Image(systemName: "car.side.fill")
                            .resizable()
                            .scaledToFit()
                            .foregroundStyle(Color(hex: s.paintColor))
                            .padding(.horizontal, 16)
                            .padding(.top, 34)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: 112)
                .padding(.top, 14)
                HStack(spacing: 6) {
                    if s.bodyKnown { Pill(text: s.locked ? "Locked" : "Unlocked", icon: s.locked ? "lock.fill" : "lock.open.fill",
                                          tint: s.locked ? .primary : .orange) }
                    if s.charging { Pill(text: "Charging", icon: "bolt.fill", tint: .green) }
                    else if s.pluggedIn { Pill(text: "Plugged in", icon: "powerplug.fill") }
                    if s.sentry { Pill(text: "Sentry", icon: "record.circle", tint: .red) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !tires.isEmpty {
                HStack(spacing: 8) {
                    ForEach(tires) { t in
                        HStack(spacing: 2) {
                            Text(t.id).foregroundStyle(.secondary)
                            Text(t.value).fontWeight(.medium)
                        }
                    }
                    Text(s.unit("sensor", "tire_pressure_front_left")).foregroundStyle(.tertiary)
                }
                .font(.caption)
                .foregroundStyle(tireWarn ? Color.orange : Color.primary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private struct Tire: Identifiable { let id: String; let value: String }
    private var tires: [Tire] {
        [("FL", "front_left"), ("FR", "front_right"), ("RL", "rear_left"), ("RR", "rear_right")].compactMap { pair -> Tire? in
            let v = s.num("sensor", "tire_pressure_" + pair.1)
            if v.isNaN { return nil }
            return Tire(id: pair.0, value: fmt(v, s.unit("sensor", "tire_pressure_" + pair.1) == "bar" ? 1 : 0))
        }
    }
    private var tireWarn: Bool { s.warnings.contains { $0.contains("tire") } }
}

private struct ChargingCard: View {
    @Environment(Store.self) var s
    @State var limit: Double = 80
    @State var dragging = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: "bolt.fill").font(.headline).lineLimit(1)
                HStack {
                    StatLabel(label: "Power", value: fmt(s.num("sensor", "charger_power"), 1, "kW"))
                    StatLabel(label: "Added", value: fmt(s.energyAdded, 1, "kWh"))
                    StatLabel(label: "Cost", value: s.costApplies ? "≈ " + s.money(s.sessionCost) : s.fastCharging ? "Billed by Tesla" : "Away")
                    StatLabel(label: "Rate", value: fmt(s.num("sensor", "charge_rate"), 0, s.unit("sensor", "charge_rate")))
                }
                HStack(spacing: 8) {
                    Text("Limit").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { limit }, set: { limit = $0.rounded() }), in: 50...100, onEditingChanged: { editing in
                        dragging = editing
                        if !editing && limit != s.chargeLimit { s.setChargeLimit(limit) }
                    })
                    .disabled(s.connState != "live" || s.busy.contains("limit"))
                    Text("\(Int(limit))%").monospacedDigit().frame(width: 38, alignment: .trailing)
                    Button {
                        s.toggleCharging()
                    } label: {
                        Label(s.charging ? "Stop" : "Start", systemImage: s.charging ? "stop.fill" : "play.fill")
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(s.connState != "live" || s.busy.contains("charge")
                              || s.chargingState == "disconnected" || s.chargingState == "complete")
                }
            }
        }
        .onAppear { if !s.chargeLimit.isNaN { limit = s.chargeLimit } }
        .onChange(of: s.chargeLimit) { _, v in if !dragging && !v.isNaN { limit = v } }
    }

    private var title: String {
        let left = s.untilIso(s.sv("sensor", "time_to_full_charge"))
        let fc = s.fastCharging ? " · \(s.fastCharger)" : ""
        if s.charging { return "Charging" + fc + (left.isEmpty ? "" : " · \(left) left") }
        switch s.chargingState {
        case "complete": return "Charge complete"
        case "stopped": return "Plugged in · stopped"
        case "no_power": return "Plugged in · no power"
        default: return "Plugged in"
        }
    }
}

private struct DrivingCard: View {
    @Environment(Store.self) var s

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                if s.ok(s.sv("sensor", "destination")) {
                    Label("To \(s.sv("sensor", "destination"))", systemImage: "location.fill").font(.headline).lineLimit(1)
                }
                HStack {
                    StatLabel(label: "Speed", value: fmt(s.num("sensor", "speed"), 0, s.unit("sensor", "speed")))
                    StatLabel(label: "Power", value: fmt(s.num("sensor", "power"), 0, "kW"))
                    StatLabel(label: "Arrival", value: { let v = s.untilIso(s.sv("sensor", "time_to_arrival")); return v.isEmpty ? "–" : v }())
                    StatLabel(label: "On arrival", value: fmt(s.num("sensor", "state_of_charge_at_arrival"), 0, "%"))
                }
            }
        }
    }
}

/// The action buttons. Risky ones (unlock, frunk, trunk, garage) need a second click.
private struct Actions: View {
    @Environment(Store.self) var s
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            // Lock state known: one toggle. Unknown (no report since an HA
            // reload): offer both, so the car is never uncontrollable.
            if s.bodyKnown {
                ActionButton(title: s.locked ? (s.armed == "unlock" ? "Confirm unlock" : "Unlock") : "Lock",
                             icon: s.locked ? "lock.open" : "lock", busyKey: "lock", armed: s.armed == "unlock") {
                    if !s.locked || s.confirm("unlock", s.confirmUnlock) { s.toggleLock() }
                }
            } else {
                ActionButton(title: "Lock", icon: "lock", busyKey: "lock") { s.lock() }
                ActionButton(title: s.armed == "unlock" ? "Confirm unlock" : "Unlock", icon: "lock.open", busyKey: "lock",
                             armed: s.armed == "unlock") {
                    if s.confirm("unlock", s.confirmUnlock) { s.unlock() }
                }
            }
            ActionButton(title: s.climateOn ? "Climate off" : "Climate on", icon: "fan", busyKey: "climate") { s.toggleClimate() }
            ActionButton(title: s.sentry ? "Sentry off" : "Sentry on", icon: "video", busyKey: "sentry") { s.toggleSentry() }
            ActionButton(title: s.sv("cover", "charge_port_door") == "open" ? "Close port" : "Open port",
                         icon: "powerplug", busyKey: "port") { s.toggleChargePort() }

            // The frunk only opens remotely (it's closed by hand).
            let frunkOpen = s.bodyKnown && s.sv("cover", "frunk") == "open"
            ActionButton(title: frunkOpen ? "Frunk open" : s.armed == "frunk" ? "Confirm frunk" : "Open frunk",
                         icon: "car.side.front.open", busyKey: "frunk", armed: s.armed == "frunk", enabled: !frunkOpen) {
                if s.confirm("frunk") { s.openFrunk() }
            }
            // Power liftgate: open and close. State unknown: offer both.
            if s.bodyKnown {
                let trunkOpen = s.sv("cover", "trunk") == "open"
                ActionButton(title: trunkOpen ? "Close trunk" : s.armed == "trunk" ? "Confirm trunk" : "Open trunk",
                             icon: "car.side.rear.open", busyKey: "trunk", armed: s.armed == "trunk") {
                    if trunkOpen { s.closeTrunk() } else if s.confirm("trunk") { s.openTrunk() }
                }
            } else {
                ActionButton(title: s.armed == "trunk" ? "Confirm trunk" : "Open trunk", icon: "car.side.rear.open",
                             busyKey: "trunk", armed: s.armed == "trunk") {
                    if s.confirm("trunk") { s.openTrunk() }
                }
                ActionButton(title: "Close trunk", icon: "car.side.rear.open", busyKey: "trunk") { s.closeTrunk() }
            }
            ActionButton(title: "Flash lights", icon: "headlight.high.beam", busyKey: "flash") { s.flashLights() }
            if s.nearHome && s.has("button", "homelink") {
                ActionButton(title: s.armed == "garage" ? "Confirm garage" : "Garage", icon: "house",
                             busyKey: "homelink", armed: s.armed == "garage") {
                    if s.confirm("garage") { s.homelink() }
                }
            }
        }
    }
}

struct ActionButton: View {
    @Environment(Store.self) var s
    let title: String
    let icon: String
    let busyKey: String
    var armed = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if s.busy.contains(busyKey) {
                    ProgressView().controlSize(.small).frame(width: 16, height: 16)
                } else {
                    Image(systemName: icon).frame(width: 16)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(SoftButtonStyle(on: armed))
        .disabled(s.connState != "live" || s.busy.contains(busyKey) || !enabled)
    }
}
