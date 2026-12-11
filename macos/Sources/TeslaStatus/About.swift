import AppKit
import SwiftUI

/// Who made the app, shown in the About view (the same on Windows and Linux).
enum About {
    static let developer = "Christopher Martin"
    static let github = URL(string: "https://github.com/c85")!
    static let linkedin = URL(string: "https://www.linkedin.com/in/chrismartin30/")!
    /// From Info.plist, which build.sh fills in from the release; a plain `swift build` has none.
    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return v.isEmpty || v == "0.0.0" ? "Development build" : "Version \(v)"
    }
}

/// The About view, shown over the panel from the info button in the footer.
struct AboutView: View {
    var close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("About").font(.headline)
                HStack {
                    Button(action: close) {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .keyboardShortcut(.cancelAction)
                    Spacer()
                }
            }
            Divider().padding(.top, 10)

            VStack(spacing: 6) {
                Image(systemName: "car.side")
                    .font(.system(size: 30))
                    .frame(width: 64, height: 64)
                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.primary.opacity(0.09)))
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
                Text("Tesla Status").font(.title2.weight(.semibold))
                Text(About.version).foregroundStyle(.secondary)
                Divider().padding(.vertical, 12)
                Text("DEVELOPER").font(.caption).foregroundStyle(.secondary)
                Text(About.developer).font(.headline)
                HStack(spacing: 8) {
                    LinkButton(title: "GitHub", logo: BrandLogo.github, url: About.github)
                    LinkButton(title: "LinkedIn", logo: BrandLogo.linkedin, url: About.linkedin)
                }
                .padding(.top, 8)
            }
            .padding(.top, 24)
            Spacer(minLength: 0)
        }
    }

    private struct LinkButton: View {
        let title: String
        let logo: String
        let url: URL
        var body: some View {
            Button { NSWorkspace.shared.open(url) } label: {
                HStack(spacing: 6) {
                    SVGShape(d: logo)
                        .fill(style: FillStyle(eoFill: true))
                        .frame(width: 15, height: 15)
                        .accessibilityHidden(true)
                    Text(title)
                }
            }
            .buttonStyle(SoftButtonStyle())
            .help(url.absoluteString)
        }
    }
}

/// The GitHub and LinkedIn marks as SVG paths on a 24-unit square. GitHub's is from
/// Simple Icons (CC0); LinkedIn's "in" square is drawn here. Windows and Linux use the same paths.
enum BrandLogo {
    static let github = "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"
    static let linkedin = "M2.5 0H21.5C22.88 0 24 1.12 24 2.5V21.5C24 22.88 22.88 24 21.5 24H2.5C1.12 24 0 22.88 0 21.5V2.5C0 1.12 1.12 0 2.5 0ZM3.56 9H7.12V20.45H3.56ZM5.34 3.31C6.48 3.31 7.4 4.23 7.4 5.37C7.4 6.51 6.48 7.43 5.34 7.43C4.2 7.43 3.28 6.51 3.28 5.37C3.28 4.23 4.2 3.31 5.34 3.31ZM9.35 9H12.76V10.56H12.81C13.29 9.63 14.45 8.46 16.18 8.46C19.78 8.46 20.45 10.83 20.45 13.35V20.45H16.89V14.88C16.89 13.55 16.87 11.85 15.04 11.85C13.19 11.85 12.9 13.29 12.9 14.79V20.45H9.35Z"
}

/// An SVG path (M L H V C S Z, absolute or relative) drawn in a `size`-unit square, scaled to fit.
struct SVGShape: Shape {
    let d: String
    var size: CGFloat = 24

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / size
        return SVGShape.parse(d).applying(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: rect.minX, ty: rect.minY))
    }

    static func parse(_ d: String) -> Path {
        let re = try! NSRegularExpression(pattern: "[MmLlHhVvCcSsZz]|[-+]?(?:\\d*\\.\\d+|\\d+\\.?)(?:[eE][-+]?\\d+)?")
        let ns = d as NSString
        let tokens = re.matches(in: d, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        var path = Path()
        var i = 0, cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero, lastCtrl: CGPoint? = nil
        func num() -> CGFloat { defer { i += 1 }; return i < tokens.count ? CGFloat(Double(tokens[i]) ?? 0) : 0 }
        func pt(_ rel: Bool) -> CGPoint { let x = num(), y = num(); return rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y) }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter { cmd = c; i += 1 }
            let rel = cmd.isLowercase
            switch cmd.uppercased() {
            case "M":
                cur = pt(rel); start = cur; path.move(to: cur)
                cmd = rel ? "l" : "L"          // more pairs after a move are lines
                lastCtrl = nil
            case "L": cur = pt(rel); path.addLine(to: cur); lastCtrl = nil
            case "H": let x = num(); cur.x = rel ? cur.x + x : x; path.addLine(to: cur); lastCtrl = nil
            case "V": let y = num(); cur.y = rel ? cur.y + y : y; path.addLine(to: cur); lastCtrl = nil
            case "C":
                let c1 = pt(rel), c2 = pt(rel), p = pt(rel)
                path.addCurve(to: p, control1: c1, control2: c2); cur = p; lastCtrl = c2
            case "S":
                let c1 = lastCtrl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = pt(rel), p = pt(rel)
                path.addCurve(to: p, control1: c1, control2: c2); cur = p; lastCtrl = c2
            case "Z":
                path.closeSubpath(); cur = start; lastCtrl = nil
                if i < tokens.count, tokens[i].first?.isLetter == false { cmd = "L" }
            default: i += 1
            }
        }
        return path
    }
}
