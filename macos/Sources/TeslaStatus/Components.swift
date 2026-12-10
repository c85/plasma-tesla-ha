import SwiftUI

/// Borderless button with a soft gray fill; highlighted when switched on or pressed.
struct SoftButtonStyle: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        SoftButtonBody(configuration: configuration, on: on)
    }
}

private struct SoftButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let on: Bool
    @Environment(\.isEnabled) var enabled
    @State var hover = false

    var body: some View {
        configuration.label
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(fill))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: on)
    }
    private var fill: Color {
        if on || configuration.isPressed { return Color.accentColor.opacity(configuration.isPressed ? 0.45 : 0.35) }
        return Color.primary.opacity(hover && enabled ? 0.16 : 0.09)
    }
}

/// Small caption over a value.
struct StatLabel: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

struct Pill: View {
    let text: String
    var icon: String? = nil
    var tint: Color = .primary
    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.caption)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .foregroundStyle(tint == .primary ? Color.primary : tint)
        .background(Capsule().fill(tint.opacity(tint == .primary ? 0.1 : 0.18)))
    }
}

/// Battery gauge: a 270° arc with a tick at the charge limit.
struct BatteryRing: View {
    let level: Double
    let limit: Double
    let charging: Bool

    /// As on Windows and Linux: green while charging, red or orange when low, otherwise the accent colour.
    private var color: Color { charging ? .green : level <= 10 ? .red : level <= 20 ? .orange : .accentColor }
    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, geo.size.height)
            let line = w * 0.075
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: line, lineCap: .round))
                Circle().trim(from: 0, to: 0.75 * max(0, min(100, level)) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                if !limit.isNaN {
                    Rectangle()
                        .fill(Color.primary.opacity(0.8))
                        .frame(width: line * 1.4, height: 2)
                        .offset(x: w / 2 - line / 2)
                        .rotationEffect(.degrees(0.75 * 360 * limit / 100))
                }
            }
            .rotationEffect(.degrees(135))
            // The stroke is centred on the circle's edge: inset by half of it
            // so the ring stays inside its frame instead of spilling out.
            .padding(line / 2)
            .frame(width: w, height: w)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
