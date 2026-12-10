import Foundation
import SwiftUI

typealias JSONObject = [String: Any]

// Loose readers for JSON values (JSONSerialization gives NSNumber / NSString / NSNull).
func jnum(_ v: Any?) -> Double? {
    if let n = v as? NSNumber { return n.doubleValue }
    if let s = v as? String { return Double(s) }
    return nil
}
func jbool(_ v: Any?) -> Bool? {
    guard let v, !(v is NSNull) else { return nil }
    if let b = v as? Bool { return b }
    if let n = v as? NSNumber { return n.boolValue }
    return nil
}
func jstr(_ v: Any?) -> String? {
    guard let v, !(v is NSNull) else { return nil }
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return nil
}

extension Dictionary where Key == String, Value == Any {
    func obj(_ k: String) -> JSONObject { self[k] as? JSONObject ?? [:] }
    func num(_ k: String) -> Double? { jnum(self[k]) }
    func bool(_ k: String) -> Bool? { jbool(self[k]) }
    func str(_ k: String) -> String? { jstr(self[k]) }
    func has(_ k: String) -> Bool { if let v = self[k], !(v is NSNull) { return true }; return false }
}

/// A number as HA would write it in a state: no trailing ".0".
func numStr(_ v: Double) -> String {
    if v == v.rounded() && abs(v) < 1e15 { return String(Int(v)) }
    return String(v)
}

func fmt(_ v: Double, _ digits: Int, _ unit: String = "") -> String {
    guard !v.isNaN else { return "–" }
    let p = pow(10, Double(digits))
    let s = String(format: "%.\(digits)f", (v * p).rounded() / p)
    return unit.isEmpty ? s : s + " " + unit
}

func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

func haversine(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
    let r = 6371000.0, toR = Double.pi / 180
    let dLat = (la2 - la1) * toR, dLon = (lo2 - lo1) * toR
    let a = pow(sin(dLat / 2), 2) + cos(la1 * toR) * cos(la2 * toR) * pow(sin(dLon / 2), 2)
    return 2 * r * asin(sqrt(a))
}

func urlEncode(_ s: String) -> String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-_.~")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

enum ISO {
    static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    static let frac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static func parse(_ s: String) -> Date? { frac.date(from: s) ?? plain.date(from: s) }
    static func string(_ d: Date) -> String { plain.string(from: d) }
}

enum HTTP {
    /// One JSON request. Returns (HTTP status or 0 if unreachable, parsed body).
    static func send(_ url: String, method: String = "GET", token: String, body: JSONObject? = nil,
                     timeout: TimeInterval = 100) async -> (Int, Any?) {
        let (status, data, _) = await fetch(url, method: method, token: token, body: body, timeout: timeout)
        return (status, data)
    }

    /// Like send, plus the seconds the server asked us to wait (Retry-After), if it did.
    static func fetch(_ url: String, method: String = "GET", token: String, body: JSONObject? = nil,
                      timeout: TimeInterval = 100) async -> (Int, Any?, Double?) {
        guard let u = URL(string: url) else { return (0, nil, nil) }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body, JSONSerialization.isValidJSONObject(body) {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: r)
            let http = resp as? HTTPURLResponse
            let wait = retryAfter(http?.value(forHTTPHeaderField: "Retry-After"))
            return (http?.statusCode ?? 0, try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]), wait)
        } catch {
            return (0, nil, nil)
        }
    }

    /// A Retry-After header, as seconds from now: either a number of seconds or an HTTP date.
    static func retryAfter(_ header: String?, now: Date = Date()) -> Double? {
        guard let h = header?.trimmingCharacters(in: .whitespaces), !h.isEmpty else { return nil }
        if let s = Double(h) { return max(0, s) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: h).map { max(0, $0.timeIntervalSince(now)) }
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x5f6266
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// One entity, shaped like a Home Assistant state. Cloud sources are translated
/// into the same shape so the rest of the app doesn't care where data came from.
struct Entity {
    var s: String
    var a: JSONObject
    var lc: Double          // last changed (epoch seconds)
    var lu: Double          // last updated
    var fallback = false    // a last-known value standing in for an unknown one
}

struct LastKnown {
    var s: String
    var a: JSONObject
    var t: Double
    var since: Double
}

struct Val {
    var s: String
    var a: JSONObject
}
