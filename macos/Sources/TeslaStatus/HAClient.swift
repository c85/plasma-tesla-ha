import Foundation

/// Home Assistant websocket. Store does the protocol; this only moves messages.
@MainActor
final class HAClient {
    var onMessage: @MainActor (JSONObject) -> Void = { _ in }
    var onClosed: @MainActor (String) -> Void = { _ in }

    private var task: URLSessionWebSocketTask?
    private var generation = 0
    var isOpen: Bool { task != nil }

    func open(_ url: URL) {
        close()
        generation += 1
        let gen = generation
        let t = URLSession.shared.webSocketTask(with: url)
        t.maximumMessageSize = 64 * 1024 * 1024     // get_states / history can be large
        task = t
        t.resume()
        Task { @MainActor [weak self] in
            while true {
                do {
                    let msg = try await t.receive()
                    guard let self, gen == self.generation else { return }
                    var text: String?
                    switch msg {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    if let data = text?.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? JSONObject {
                        self.onMessage(obj)
                    }
                } catch {
                    guard let self, gen == self.generation else { return }
                    self.task = nil
                    self.onClosed(error.localizedDescription)
                    return
                }
            }
        }
    }

    /// Closing on purpose doesn't report onClosed.
    func close() {
        generation += 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func send(_ obj: JSONObject) {
        guard let t = task, JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return }
        t.send(.string(s)) { _ in }
    }
}
