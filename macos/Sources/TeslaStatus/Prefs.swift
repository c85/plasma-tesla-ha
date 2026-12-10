import Foundation

/// Settings, in UserDefaults (the Settings window binds to the same keys).
enum Pref {
    static let d = UserDefaults.standard

    static func register() { d.register(defaults: defaults) }

    static let defaults: [String: Any] = [
        "backend": "ha", "haUrl": "", "vehiclePrefix": "", "vehicleId": "", "tokenRev": 0,
        "homeLat": "", "homeLon": "",
        "paintColor": "#5f6266", "useRender": true, "carModel": "my",
        "paintCode": "", "trimCode": "", "wheelCode": "", "interiorCode": "",
        "menuShowRange": false, "showMap": true, "electricityRate": 0.15, "homelinkRadius": 300,
        "confirmUnlock": true, "notifyChargeDone": true, "notifyLeftOpen": true, "notifyHotCabin": true,
        "hotCabinThreshold": 105, "appearance": "system",
    ]

    static func str(_ k: String) -> String { (d.string(forKey: k) ?? "").trimmingCharacters(in: .whitespaces) }
    static func bool(_ k: String) -> Bool { d.bool(forKey: k) }
    static func double(_ k: String) -> Double { d.double(forKey: k) }

    static var backend: String { let b = str("backend"); return b.isEmpty ? "ha" : b }
    static var haUrl: String {
        var s = str("haUrl")
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
    static var homeLat: Double { Double(str("homeLat")) ?? .nan }
    static var homeLon: Double { Double(str("homeLon")) ?? .nan }

    struct Option { let name: String; var color = ""; let code: String }
    static let paints = [
        Option(name: "Stealth Grey", color: "#5f6266", code: "PN01"), Option(name: "Diamond Black", color: "#1c1d20", code: "PX02"),
        Option(name: "Pearl White", color: "#e9e9e6", code: "PPSW"), Option(name: "Quicksilver", color: "#a7a9ac", code: "PN00"),
        Option(name: "Ultra Red", color: "#9e1b22", code: "PR01"), Option(name: "Deep Blue", color: "#1f3a63", code: "PPSB"),
        Option(name: "Solid Black", color: "#121212", code: "PBSB"), Option(name: "Midnight Silver", color: "#4b4e52", code: "PMNG"),
    ]
    static let models = [Option(name: "Model Y", code: "my"), Option(name: "Model 3", code: "m3"),
                         Option(name: "Model S", code: "ms"), Option(name: "Model X", code: "mx")]
}
