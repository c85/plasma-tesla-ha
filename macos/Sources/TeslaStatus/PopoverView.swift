import AppKit
import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case overview = "Overview", climate = "Climate", schedule = "Schedule", history = "History", map = "Map"
    var id: String { rawValue }
}

struct PopoverView: View {
    @Environment(Store.self) var s
    @State var tab: Tab
    /// The tallest the tab content has been. Shorter tabs keep this height, so
    /// switching tabs doesn't resize the panel (the menu bar window fits its content).
    @State private var tabHeight: CGFloat = 0
    @State private var showAbout = false

    init(tab: Tab = .overview, about: Bool = false) {
        _tab = State(initialValue: tab)
        _showAbout = State(initialValue: about)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if s.hasData {
                Header()
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases.filter { $0 != .map || s.showMap }) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if !s.actionError.isEmpty {
                    Label(s.actionError, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Group {
                    switch tab {
                    case .overview: OverviewTab()
                    case .climate: ClimateTab()
                    case .schedule: ScheduleTab()
                    case .history: HistoryTab()
                    case .map: MapTab()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { tabHeight = max(tabHeight, g.size.height) }
                        .onChange(of: g.size.height) { _, h in tabHeight = max(tabHeight, h) }
                })
                .frame(minHeight: tabHeight, alignment: .top)

                Footer(showAbout: { showAbout = true })
            } else {
                Placeholder()
            }
        }
        // About covers the panel without changing its size.
        .opacity(showAbout ? 0 : 1)
        .allowsHitTesting(!showAbout)
        .accessibilityHidden(showAbout)
        .overlay(alignment: .top) {
            if showAbout { AboutView(close: { showAbout = false }) }
        }
        .padding(14)
        .frame(width: 440)
        .onAppear { s.popoverOpen = true }
        .onDisappear { s.popoverOpen = false; s.armed = ""; showAbout = false }
    }
}

// MARK: header

private struct Header: View {
    @Environment(Store.self) var s

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(s.carName).font(.title2.weight(.semibold))
                    if s.awake || s.asleep || s.usingCache {
                        Pill(text: stateText, tint: s.awake && !s.usingCache ? .green : .primary)
                    }
                }
                Text(s.statusLine).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            // The buttons are different heights: centre them on one line.
            HStack(alignment: .center, spacing: 8) {
            if !s.awake && s.has("button", "wake") {
                Button {
                    if s.confirm("wake") { s.wake() }
                } label: {
                    Label(s.armed == "wake" ? "Wake?" : "Wake", systemImage: "power")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(SoftButtonStyle(on: s.armed == "wake"))
                .disabled(s.connState != "live" || s.busy.contains("wake"))
                .help("Wake the car to refresh its data (click twice)")
            }
            ThemeButton()
            AppMenu()
            }
        }
    }

    private var stateText: String {
        if s.awake && !s.usingCache { return "Online" }
        if s.usingCache { return "Last known · \(s.ago(s.dataAsOf)) old" }
        if s.stale { return "Asleep · data \(s.ago(s.dataAsOf)) old" }
        return "Asleep"
    }
}

/// Opens the Settings window in front of other apps. A menu bar app
/// (LSUIElement) isn't the active app, so SettingsLink alone opens the
/// window behind whatever you were using, which looks like nothing happened.
struct SettingsButton<Label: View>: View {
    @Environment(\.openSettings) private var openSettings
    @ViewBuilder var label: () -> Label

    var body: some View {
        Button {
            NSApp.activate()
            openSettings()
            // The window may not exist until the next run loop pass.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                let w = NSApp.windows.first {
                    $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window"
                        || ($0.title.contains("Settings") && $0.canBecomeMain)
                }
                NSApp.activate()
                w?.makeKeyAndOrderFront(nil)
                w?.orderFrontRegardless()
            }
        } label: { label() }
    }
}

/// Sun in light mode, moon in dark: switches the panel (and Settings) to the other one.
struct ThemeButton: View {
    @Environment(Store.self) var s
    @Environment(\.colorScheme) var scheme

    var body: some View {
        let dark = scheme == .dark
        Button { s.toggleAppearance(showingDark: dark) } label: {
            Image(systemName: dark ? "moon" : "sun.max")
                .frame(width: 16, height: 16)
                .padding(5)
                .foregroundStyle(Color.accentColor)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.opacity(0.15)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(dark ? "Switch to light mode" : "Switch to dark mode")
        .accessibilityLabel(dark ? "Switch to light mode" : "Switch to dark mode")
    }
}

/// The gear menu: settings, reconnect, quit.
struct AppMenu: View {
    @Environment(Store.self) var s

    var body: some View {
        Menu {
            SettingsButton { Text("Settings…") }
                .keyboardShortcut(",")
            Button("Reconnect") { s.reconnect() }
            if s.isHA && !s.haUrl.isEmpty {
                Button("Open Home Assistant") {
                    if let u = URL(string: s.haUrl) { NSWorkspace.shared.open(u) }
                }
            }
            if !s.isHA && !s.lat.isNaN {
                Button("Set Home to the Car's Current Location") { s.setHomeHere() }
            }
            Divider()
            Button("Quit Tesla Status") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(height: 26)      // as tall as the sun/moon button beside it
    }
}

// MARK: footer

private struct Footer: View {
    @Environment(Store.self) var s
    var showAbout: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: showAbout) { Image(systemName: "info.circle") }
                .buttonStyle(.plain)
                .help("About Tesla Status")
                .accessibilityLabel("About Tesla Status")
            Text(software).lineLimit(1)
            Spacer()
            Text(updated)
            Circle()
                .fill(s.connState == "live" ? Color.green : Color.red)
                .frame(width: 6, height: 6)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var software: String {
        let v = jstr(s.attr("update", "update", "installed_version")) ?? ""
        let latest = jstr(s.attr("update", "update", "latest_version")) ?? ""
        var out = v.isEmpty ? "" : "Software \(v)"
        if s.sv("update", "update") == "on" && !latest.isEmpty { out += " · \(latest) available" }
        return out
    }
    private var updated: String {
        if s.stale { return "data from \(s.ago(s.dataAsOf)) ago" }
        let t = s.lastUpdate
        if t <= 0 { return "" }
        let a = s.ago(t)
        return a == "now" ? "updated just now" : "updated \(a) ago"
    }
}

// MARK: not connected

private struct Placeholder: View {
    @Environment(Store.self) var s

    var needsSetup: Bool { s.connState == "notoken" || s.connState == "setup" }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer()
                AppMenu()
            }
            Image(systemName: needsSetup ? "car.side" : s.connState == "error" ? "exclamationmark.triangle" : "car.side")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(needsSetup ? "Connect your Tesla"
                 : s.connState == "error" ? "Can't connect to \(s.sourceName)"
                 : "Connecting to \(s.sourceName)…")
                .font(.title3.weight(.semibold))
            if !s.lastError.isEmpty {
                Text(s.lastError)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if needsSetup {
                SettingsButton { Label("Open Settings…", systemImage: "gearshape") }
                    .buttonStyle(SoftButtonStyle())
            } else if s.connState == "error" {
                Button { s.reconnect() } label: { Label("Retry", systemImage: "arrow.clockwise") }
                    .buttonStyle(SoftButtonStyle())
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 16)
    }
}
