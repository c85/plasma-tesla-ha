import AppKit
import SwiftUI

/// The app icon, drawn in code so the repo needs no image files.
enum AppIcon {
    struct Art: View {
        var body: some View {
            ZStack {
                RoundedRectangle(cornerRadius: 230, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: "#2b2f36"), Color(hex: "#121418")], startPoint: .top, endPoint: .bottom))
                    .frame(width: 824, height: 824)
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 46, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .frame(width: 560, height: 560)
                Circle().trim(from: 0, to: 0.48)
                    .stroke(Color(hex: "#34c759"), style: StrokeStyle(lineWidth: 46, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .frame(width: 560, height: 560)
                CarMark()
                    .fill(.white, style: FillStyle(eoFill: true))
                    .frame(width: 300, height: 240)
                    .offset(y: 10)
            }
            .frame(width: 1024, height: 1024)
        }
    }

    @MainActor
    static func render(to path: String) -> Bool {
        let r = ImageRenderer(content: Art())
        r.scale = 1
        guard let cg = r.cgImage else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}

/// The car in the icon: a front view with a lightning bolt cut out, drawn here (our own shape,
/// not an SF Symbol: Apple's licence doesn't allow those in app icons or off Apple platforms).
/// Drawn on a 100 × 80 grid and scaled to fit.
struct CarMark: Shape {
    func path(in r: CGRect) -> Path {
        let sx = r.width / 100, sy = r.height / 80
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        var p = Path()
        // Roof and windscreen frame, narrowing to the top.
        p.move(to: pt(27, 6))
        p.addLine(to: pt(73, 6))
        p.addQuadCurve(to: pt(80, 11), control: pt(78, 6))
        p.addLine(to: pt(88, 32))
        p.addLine(to: pt(12, 32))
        p.addLine(to: pt(20, 11))
        p.addQuadCurve(to: pt(27, 6), control: pt(22, 6))
        p.closeSubpath()
        // Body.
        p.addRoundedRect(in: CGRect(x: r.minX + 4 * sx, y: r.minY + 28 * sy, width: 92 * sx, height: 34 * sy),
                         cornerSize: CGSize(width: 12 * sx, height: 12 * sy), style: .continuous)
        // Wheels.
        for x in [12.0, 74.0] {
            p.addRoundedRect(in: CGRect(x: r.minX + x * sx, y: r.minY + 56 * sy, width: 14 * sx, height: 18 * sy),
                             cornerSize: CGSize(width: 4 * sx, height: 4 * sy), style: .continuous)
        }
        // The bolt, cut out (even-odd fill).
        var bolt = Path()
        bolt.move(to: pt(55, 16))
        bolt.addLine(to: pt(39, 44))
        bolt.addLine(to: pt(49, 44))
        bolt.addLine(to: pt(45, 64))
        bolt.addLine(to: pt(62, 35))
        bolt.addLine(to: pt(52, 35))
        bolt.addLine(to: pt(56, 16))
        bolt.closeSubpath()
        return p.subtracting(bolt)      // also merges the overlapping roof, body and wheels
    }
}
