import AppKit
import SwiftUI

@main
struct TeslaStatusApp: App {
    @State var store: Store

    init() {
        // build.sh: `TeslaStatus --render-icon out.png` draws the app icon and exits.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-icon"), i + 1 < args.count {
            exit(AppIcon.render(to: args[i + 1]) ? 0 : 1)
        }
        if PreviewShot.requested { PreviewShot.prepare() } else { Notifier.shared.setup() }
        let store = Store()
        _store = State(initialValue: store)
        if PreviewShot.requested { PreviewShot.run(store) }
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
                .environment(store)
                .environment(store.schedules)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}

struct MenuBarLabel: View {
    let store: Store
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: store.menuIcon)
            if !store.menuTitle.isEmpty { Text(store.menuTitle) }
        }
    }
}
