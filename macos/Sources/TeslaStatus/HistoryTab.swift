import Charts
import SwiftUI

struct HistoryTab: View {
    @Environment(Store.self) var s

    var body: some View {
        let h = s.history
        let pts = points(h)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Battery level").font(.headline)
                if s.historyLoading { ProgressView().controlSize(.small) }
                Spacer()
                Button("24 h") { s.loadHistory(24) }.buttonStyle(SoftButtonStyle(on: s.historyHours == 24))
                Button("7 days") { s.loadHistory(168) }.buttonStyle(SoftButtonStyle(on: s.historyHours == 168))
            }

            Chart {
                ForEach(h.charging.indices, id: \.self) { i in
                    RectangleMark(xStart: .value("From", date(h.charging[i].start)),
                                  xEnd: .value("To", date(h.charging[i].end)),
                                  yStart: .value("Low", 0), yEnd: .value("High", 100))
                        .foregroundStyle(Color.green.opacity(0.16))
                }
                if !s.chargeLimit.isNaN {
                    RuleMark(y: .value("Limit", s.chargeLimit))
                        .foregroundStyle(Color.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                ForEach(pts.indices, id: \.self) { i in
                    AreaMark(x: .value("Time", date(pts[i].t)), y: .value("Battery", pts[i].v))
                        .foregroundStyle(LinearGradient(colors: [Color.green.opacity(0.25), Color.green.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", date(pts[i].t)), y: .value("Battery", pts[i].v))
                        .foregroundStyle(Color.green)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: date(h.from)...date(max(h.to, h.from + 1)))
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { v in
                AxisGridLine()
                AxisValueLabel { if let n = v.as(Int.self) { Text("\(n)%") } }
            } }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: s.historyHours > 24 ? 7 : 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: s.historyHours > 24 ? .dateTime.weekday(.abbreviated) : .dateTime.hour(),
                                   collisionResolution: .greedy)
                }
            }
            .padding(.trailing, 6)
            .frame(height: 170)

            HStack {
                StatLabel(label: "Used", value: "\(Int(used(pts).rounded()))%")
                StatLabel(label: "Charged", value: "\(Int(gained(pts).rounded()))%")
                StatLabel(label: "Sessions", value: "\(h.charging.count)")
                StatLabel(label: "Last session", value: s.energyAdded.isNaN ? "–"
                          : fmt(s.energyAdded, 1, "kWh") + (s.atHome ? " · " + s.money(s.costOf(s.energyAdded)) : ""))
            }
            HStack {
                RoundedRectangle(cornerRadius: 2).fill(Color.green.opacity(0.3)).frame(width: 12, height: 8)
                Text("charging")
                Spacer()
                Text("Home rate \(s.currencySymbol)\(String(format: "%.2f", s.rate))/kWh")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
    /// Carry the last value on to the end of the window.
    private func points(_ h: HistorySeries) -> [HistoryPoint] {
        var p = h.battery
        if let last = p.last, last.t < h.to { p.append(HistoryPoint(t: h.to, v: last.v)) }
        return p
    }
    private func used(_ p: [HistoryPoint]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + max(0, $1.0.v - $1.1.v) }
    }
    private func gained(_ p: [HistoryPoint]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + max(0, $1.1.v - $1.0.v) }
    }
}
