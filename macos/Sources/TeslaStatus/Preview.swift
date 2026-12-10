import AppKit
import SwiftUI

/// `TeslaStatus --preview <tab> --out file.png [--dark] [--asleep] [--about]` shows the panel in a
/// window with the demo car, saves a picture of it and quits. Used by CI to
/// check the layout on a real Mac and for README screenshots.
enum PreviewShot {
    static var requested: Bool { CommandLine.arguments.contains("--preview") }

    private static func arg(_ name: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    /// Before the Store exists: use the demo car with default settings. These
    /// go in the argument domain, which overrides saved settings for this run
    /// only, so a preview never changes the Mac's own setup.
    static func prepare() {
        var run = Pref.defaults
        run["backend"] = "demo"
        UserDefaults.standard.setVolatileDomain(run, forName: UserDefaults.argumentDomain)
        Demo.asleep = CommandLine.arguments.contains("--asleep")
    }

    @MainActor
    static func run(_ store: Store) {
        let tab = Tab.allCases.first { $0.rawValue.lowercased() == (arg("--preview") ?? "").lowercased() } ?? .overview
        let out = arg("--out") ?? "preview.png"
        let dark = CommandLine.arguments.contains("--dark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let root = PopoverView(tab: tab, about: CommandLine.arguments.contains("--about"))
                .environment(store)
                .environment(store.schedules)
                .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: root)
            let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 440, height: 600),
                             styleMask: [.titled], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = host
            w.setContentSize(host.fittingSize)
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                w.setContentSize(host.fittingSize)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    let v = host
                    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(1) }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    let ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))) != nil
                    exit(ok ? 0 : 1)
                }
            }
        }
    }
}
