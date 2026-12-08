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
                Image(systemName: "bolt.car.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .frame(width: 300)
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
