import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) var store

    @AppStorage("backend") var backend = "ha"
    @AppStorage("haUrl") var haUrl = ""
    @AppStorage("vehiclePrefix") var vehiclePrefix = ""
    @AppStorage("vehicleId") var vehicleId = ""
    @AppStorage("tokenRev") var tokenRev = 0
    @AppStorage("homeLat") var homeLat = ""
    @AppStorage("homeLon") var homeLon = ""
    @AppStorage("paintColor") var paintColor = "#5f6266"
    @AppStorage("paintCode") var paintCode = ""
    @AppStorage("useRender") var useRender = true
    @AppStorage("carModel") var carModel = "my"
    @AppStorage("trimCode") var trimCode = ""
    @AppStorage("wheelCode") var wheelCode = ""
    @AppStorage("interiorCode") var interiorCode = ""
    @AppStorage("menuShowRange") var menuShowRange = false
    @AppStorage("showMap") var showMap = true
    @AppStorage("appearance") var appearance = "system"
    @AppStorage("electricityRate") var electricityRate = 0.15
    @AppStorage("confirmUnlock") var confirmUnlock = true
    @AppStorage("notifyChargeDone") var notifyChargeDone = true
    @AppStorage("notifyLeftOpen") var notifyLeftOpen = true
    @AppStorage("notifyHotCabin") var notifyHotCabin = true
    @AppStorage("hotCabinThreshold") var hotCabinThreshold = 105

    @State var tokenInput = ""
    @State var tokenStatus = ""
    @State var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State var loginNote = ""

    var body: some View {
        Form {
            Section("Connection") {
                Picker("Data source", selection: $backend) {
                    Text("Home Assistant").tag("ha")
                    Text("Tessie").tag("tessie")
                    Text("Teslemetry").tag("teslemetry")
                    Text("Demo car (made-up data)").tag("demo")
                }
                Text(sourceHelp).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                if backend == "ha" {
                    TextField("Home Assistant URL", text: $haUrl, prompt: Text("https://homeassistant.example.ts.net"))
                }
                if backend != "demo" {
                    SecureField(tokenLabel, text: $tokenInput, prompt: Text("paste it here"))
                    HStack {
                        Button("Save to Keychain") { saveToken() }
                            .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).count < 20)
                        Text(tokenStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if backend == "ha" {
                    TextField("Vehicle", text: $vehiclePrefix, prompt: Text("found automatically"))
                    Text("Leave empty to find the car automatically. With several cars, enter e.g. \"my_car\" for sensor.my_car_battery_level.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if backend != "demo" {
                    TextField("VIN", text: $vehicleId, prompt: Text("first car on the account"))
                }
            }

            if backend == "tessie" || backend == "teslemetry" {
                Section("Home") {
                    LabeledContent("Location") {
                        HStack {
                            Text(Double(homeLat).map { String(format: "%.4f, %.4f", $0, Double(homeLon) ?? 0) } ?? "Not set")
                            Button("Use the car's location") { store.setHomeHere() }.disabled(store.lat.isNaN)
                            if !homeLat.isEmpty { Button("Clear") { homeLat = ""; homeLon = "" } }
                        }
                    }
                    Text("Park at home, then use the car's location. Used for the garage button and home charging cost. (Home Assistant uses its own home zone.)")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Car") {
                Picker("Paint", selection: Binding(get: { paintCode }, set: { code in
                    paintCode = code
                    if let p = Pref.paints.first(where: { $0.code == code }) { paintColor = p.color }
                })) {
                    Text("None").tag("")
                    ForEach(Pref.paints, id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker("Model", selection: $carModel) {
                    ForEach(Pref.models, id: \.code) { Text($0.name).tag($0.code) }
                }
                Toggle("Use Tesla's configurator picture", isOn: $useRender)
                HStack {
                    TextField("Trim", text: $trimCode, prompt: Text("MTY48"))
                    TextField("Wheels", text: $wheelCode, prompt: Text("WY19P"))
                    TextField("Interior", text: $interiorCode, prompt: Text("IPB7"))
                }
                Text("Optional Tesla option codes. Without a paint, a drawn car in the chosen colour is shown.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Display") {
                Picker("Appearance", selection: $appearance) {
                    Text("Same as the Mac").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Toggle("Show range in the menu bar instead of percentage", isOn: $menuShowRange)
                Toggle("Show the Map tab", isOn: $showMap)
                TextField("Home electricity rate (per kWh)", value: $electricityRate, format: .number.precision(.fractionLength(2...3)))
            }

            Section("Safety and notifications") {
                Toggle("Require a second click to unlock", isOn: $confirmUnlock)
                Toggle("Notify when charging completes or stops early", isOn: $notifyChargeDone)
                Toggle("Notify when the car is left unlocked or open while away", isOn: $notifyLeftOpen)
                Toggle("Notify when the cabin is hot with climate off", isOn: $notifyHotCabin)
                Stepper(value: $hotCabinThreshold, in: 80...140, step: 5) {
                    Text("Hot cabin above \(hotCabinThreshold) °F (\(Int(((Double(hotCabinThreshold) - 32) * 5 / 9).rounded())) °C)")
                }
                .disabled(!notifyHotCabin)
            }

            Section {
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                    loginNote = ""
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        loginNote = "Couldn't change it: \(error.localizedDescription)"
                    }
                    refreshLoginStatus(askApproval: on)
                }))
                if !loginNote.isEmpty {
                    Text(loginNote).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !Bundle.main.bundlePath.hasPrefix("/Applications/") {
                    Text("Move Tesla Status to your Applications folder first, so it opens from the same place at every login.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 680)
        .onAppear {
            NSApp.activate()
            refreshTokenStatus()
            refreshLoginStatus()
        }
        .onChange(of: backend) { _, _ in tokenInput = ""; refreshTokenStatus() }
    }

    private var sourceHelp: String {
        switch backend {
        case "ha": return "Your Home Assistant with the Tesla Fleet, Teslemetry or Tessie integration. Needs a long-lived access token (your HA profile → Security). To manage schedules the token's user must be an administrator."
        case "tessie": return "Straight from Tessie. Needs a Tessie API token (Tessie → Settings → API)."
        case "teslemetry": return "Straight from Teslemetry. Needs a Teslemetry access token (teslemetry.com → Dashboard)."
        default: return "A made-up car, to try the app without an account."
        }
    }
    private var tokenLabel: String {
        backend == "ha" ? "Access token" : backend == "tessie" ? "Tessie API token" : "Teslemetry token"
    }

    private func refreshLoginStatus(askApproval: Bool = false) {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        if status == .requiresApproval {
            loginNote = "macOS needs your OK: turn on Tesla Status in System Settings → General → Login Items."
            if askApproval { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    private func refreshTokenStatus() {
        guard backend != "demo" else { tokenStatus = ""; return }
        if Keychain.get(backend) != nil {
            tokenStatus = "A token is saved in your keychain."
        } else if !Keychain.lastError.isEmpty {
            tokenStatus = "Couldn't read the keychain: \(Keychain.lastError)"
        } else {
            tokenStatus = "No token saved yet."
        }
    }
    private func saveToken() {
        let t = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if Keychain.set(backend, t) {
            tokenInput = ""
            tokenStatus = "Saved in your keychain."
            tokenRev += 1          // reconnects with the new token
        } else {
            tokenStatus = "Couldn't save to the keychain: \(Keychain.lastError)"
        }
    }
}
