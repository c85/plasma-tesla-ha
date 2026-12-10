import SwiftUI

struct ClimateTab: View {
    @Environment(Store.self) var s

    private struct Item: Identifiable { let id: String; let label: String; var icon = "" }
    private let modes = [
        Item(id: "off", label: "Normal", icon: "thermometer.medium"), Item(id: "keep", label: "Keep", icon: "clock"),
        Item(id: "dog", label: "Dog", icon: "dog"), Item(id: "camp", label: "Camp", icon: "tent"),
    ]
    private let heaters = [
        Item(id: "seat_heater_front_left", label: "Driver seat"), Item(id: "seat_heater_front_right", label: "Passenger"),
        Item(id: "steering_wheel_heater", label: "Wheel"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Inside").font(.caption).foregroundStyle(.secondary)
                    Text(fmt(s.insideTemp, 0) + "°")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(s.hotCabin ? Color.red : Color.primary)
                    Text("Outside " + fmt(s.num("sensor", "outside_temperature"), 0) + "°").foregroundStyle(.secondary)
                }
                Spacer()
                Button { s.setTemp(s.targetTemp - 1) } label: { Image(systemName: "minus").frame(width: 14, height: 14) }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(!canSetTemp)
                    .help("Cooler")
                VStack(spacing: 0) {
                    Text("Set to").font(.caption).foregroundStyle(.secondary)
                    Text(fmt(s.targetTemp, 0) + "°").font(.system(size: 30, weight: .semibold)).monospacedDigit()
                }
                Button { s.setTemp(s.targetTemp + 1) } label: { Image(systemName: "plus").frame(width: 14, height: 14) }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(!canSetTemp)
                    .help("Warmer")
                Toggle("", isOn: Binding(get: { s.climateOn }, set: { _ in s.toggleClimate() }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(s.connState != "live" || s.busy.contains("climate"))
                    .help(s.climateOn ? "Turn climate off" : "Turn climate on")
            }

            if s.hotCabin {
                HStack {
                    Image(systemName: "thermometer.sun.fill").foregroundStyle(.red)
                    Text("Cabin is above \(Int(s.hotThreshold.rounded()))\(s.tempUnit) with climate off.")
                    Spacer()
                    Button("Cool it down") { s.climateOnNow() }.buttonStyle(SoftButtonStyle())
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.12)))
            }

            Text("Mode").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(modes.filter { $0.id == "off" || presetModes.contains($0.id) }) { m in
                    Button { s.setPreset(m.id) } label: {
                        Label(m.label, systemImage: m.icon).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SoftButtonStyle(on: s.climateOn && s.climatePreset == m.id))
                    .disabled(s.connState != "live" || s.busy.contains("climate"))
                }
            }

            Text("Heaters").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(heaters.filter { s.has("select", $0.id) || s.has("switch", $0.id) }) { h in
                    let level = s.heaterLevel(h.id)
                    Button { s.cycleHeater(h.id) } label: {
                        VStack(spacing: 1) {
                            Text(h.label)
                            Text(s.ok(level) ? cap(level) : "–").foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SoftButtonStyle(on: s.ok(level) && level != "off"))
                    .disabled(s.connState != "live" || s.busy.contains(h.id))
                    .help("Click to cycle off → low → medium → high")
                }
                let defrost = s.isOn("switch", "defrost")
                Button { s.toggleDefrost() } label: {
                    VStack(spacing: 1) {
                        Text("Defrost")
                        Text(defrost ? "On" : "Off").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SoftButtonStyle(on: defrost))
                .disabled(s.connState != "live" || s.busy.contains("defrost"))
            }

            if !s.awake {
                Text("The car is asleep; any climate command will wake it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var canSetTemp: Bool { s.connState == "live" && !s.targetTemp.isNaN && !s.busy.contains("temp") }
    private var presetModes: [String] { (s.attr("climate", "climate", "preset_modes") as? [String]) ?? [] }
}
