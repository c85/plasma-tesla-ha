import SwiftUI

/// Charging windows and departure (preconditioning) times.
struct ScheduleTab: View {
    @Environment(Store.self) var s
    @Environment(Schedules.self) var model
    @State var editing: Schedule?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let e = editing {
                Editor(schedule: e, done: { editing = nil })
            } else {
                Text(s.isHA
                     ? "Run by Home Assistant automations, not the car's own schedules, so they won't appear in the Tesla app. Leave scheduled charging off in the app so the two don't conflict."
                     : "The car's own schedules, the same ones the Tesla app shows.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !model.error.isEmpty {
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(model.error).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if !s.isHA && !s.awake {
                            Button("Wake car") {
                                s.wake()
                                Task { try? await Task.sleep(nanoseconds: 30_000_000_000); model.refresh() }
                            }
                            .buttonStyle(SoftButtonStyle())
                        }
                        Button("Retry") { model.refresh() }.buttonStyle(SoftButtonStyle())
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.14)))
                }

                section(.charge, "Charging", "bolt.fill", model.charge)
                section(.precondition, "Departure", "thermometer.medium", model.precondition)

                if model.loading {
                    HStack { ProgressView().controlSize(.small); Text("Loading schedules…").foregroundStyle(.secondary) }
                }
            }
        }
        .onAppear { if !model.loaded && !model.loading { model.refresh() } }
        .onChange(of: s.connState) { _, v in if v == "live" && !model.loaded && !model.loading { model.refresh() } }
    }

    @ViewBuilder
    private func section(_ kind: Schedule.Kind, _ title: String, _ icon: String, _ items: [Schedule]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer()
                Button { editing = Schedule.blank(kind) } label: { Label("Add", systemImage: "plus") }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(s.connState != "live" || !model.loaded || items.count >= model.maxPerKind)
            }
            if model.loaded && items.isEmpty {
                Text(kind == .charge ? "No charging schedules" : "No departure schedules").foregroundStyle(.secondary)
            }
            ForEach(items, id: \.id) { item in
                Row(item: item, edit: { editing = item })
            }
        }
    }

    private struct Row: View {
        @Environment(Store.self) var s
        @Environment(Schedules.self) var model
        let item: Schedule
        let edit: () -> Void

        var body: some View {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(ScheduleFormat.summary(item)).font(.body.weight(.medium))
                    Text([item.name, ScheduleFormat.days(item.days, item.oneTime), place].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if model.busyId == (item.id ?? "") { ProgressView().controlSize(.small) }
                Toggle("", isOn: Binding(get: { item.enabled }, set: { model.setEnabled(item, $0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(!model.busyId.isEmpty)
                Button(action: edit) { Image(systemName: "pencil") }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(!model.busyId.isEmpty)
                    .help("Edit")
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(item.enabled ? 0.07 : 0.035)))
            .opacity(item.enabled ? 1 : 0.7)
        }

        private var place: String {
            if s.isHA { return item.homeOnly ? "At home" : "" }
            guard let la = item.lat, let lo = item.lon else { return "" }
            if let h = s.home, haversine(la, lo, h.lat, h.lon) < 300 { return "Home" }
            return "Other location"
        }
    }
}

enum ScheduleFormat {
    static func time(_ min: Int?) -> String {
        guard let min else { return "–" }
        let m = ((min % 1440) + 1440) % 1440
        let d = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        return d.formatted(date: .omitted, time: .shortened)
    }
    static func days(_ bits: Int, _ oneTime: Bool) -> String {
        if oneTime { return "Once" }
        switch bits & 127 {
        case 127: return "Every day"
        case 62: return "Weekdays"
        case 65: return "Weekends"
        case 0: return "No days"
        default: return Schedules.daysList(bits).map { Calendar.current.shortWeekdaySymbols[$0] }.joined(separator: " ")
        }
    }
    static func summary(_ s: Schedule) -> String {
        if s.kind == .precondition { return "Ready by \(time(s.time))" }
        if s.start != nil && s.end != nil { return "\(time(s.start)) – \(time(s.end))" }
        if s.start != nil { return "Start \(time(s.start))" }
        if s.end != nil { return "Finish by \(time(s.end))" }
        return "–"
    }
}

/// Minutes after midnight <-> a time-only date picker.
private struct TimeField: View {
    @Binding var minutes: Int
    var body: some View {
        DatePicker("", selection: Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
            .labelsHidden()
            .datePickerStyle(.field)
            .frame(width: 90)
    }
}

private struct Editor: View {
    @Environment(Store.self) var s
    @Environment(Schedules.self) var model
    @State var schedule: Schedule
    let done: () -> Void
    @State var confirmDelete = false
    @State var lastStart = 23 * 60
    @State var lastEnd = 6 * 60
    @State var lastTemp = 70.0

    var isCharge: Bool { schedule.kind == .charge }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(schedule.id == nil
                 ? (isCharge ? "New charging schedule" : "New departure schedule")
                 : (isCharge ? "Edit charging schedule" : "Edit departure schedule"))
                .font(.headline)
            TextField("Name", text: $schedule.name)
                .textFieldStyle(.roundedBorder)

            // days, in the locale's week order
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    let day = (Calendar.current.firstWeekday - 1 + i) % 7
                    let on = schedule.days & (1 << day) != 0
                    Button { schedule.days ^= (1 << day) } label: {
                        Text(Calendar.current.veryShortWeekdaySymbols[day]).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SoftButtonStyle(on: on))
                    .help(Calendar.current.weekdaySymbols[day])
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                if isCharge {
                    GridRow {
                        Toggle("Start at", isOn: Binding(get: { schedule.start != nil },
                                                         set: { schedule.start = $0 ? lastStart : nil }))
                        TimeField(minutes: Binding(get: { schedule.start ?? lastStart },
                                                   set: { schedule.start = $0; lastStart = $0 }))
                            .disabled(schedule.start == nil)
                    }
                    GridRow {
                        Toggle("Stop at", isOn: Binding(get: { schedule.end != nil },
                                                        set: { schedule.end = $0 ? lastEnd : nil }))
                        TimeField(minutes: Binding(get: { schedule.end ?? lastEnd },
                                                   set: { schedule.end = $0; lastEnd = $0 }))
                            .disabled(schedule.end == nil)
                    }
                } else {
                    GridRow {
                        Text("Ready by")
                        TimeField(minutes: $schedule.time)
                    }
                    if s.isHA {
                        GridRow {
                            Text("Warm up")
                            Stepper("\(schedule.lead) min", value: $schedule.lead, in: 5...60, step: 5)
                        }
                        GridRow {
                            Toggle("Set to", isOn: Binding(get: { schedule.temp != nil },
                                                           set: { schedule.temp = $0 ? lastTemp : nil }))
                            Stepper(fmt(schedule.temp ?? lastTemp, 1) + s.tempUnit,
                                    value: Binding(get: { schedule.temp ?? lastTemp }, set: { schedule.temp = $0; lastTemp = $0 }),
                                    in: s.tempUnit == "°C" ? 15.0...28.0 : 59.0...82.0, step: 0.5)
                                .disabled(schedule.temp == nil)
                        }
                    }
                }
            }

            if s.isHA {
                Toggle("Only when the car is at home", isOn: $schedule.homeOnly)
            } else {
                Toggle("Once only", isOn: $schedule.oneTime)
                Text(placeNote).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if !model.error.isEmpty {
                Label(model.error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if schedule.id != nil {
                    Button(role: .destructive) {
                        if !confirmDelete { confirmDelete = true; return }
                        Task { if await model.remove(schedule) { done() } }
                    } label: {
                        Label(confirmDelete ? "Really delete?" : "Delete", systemImage: "trash")
                    }
                    .buttonStyle(SoftButtonStyle(on: confirmDelete))
                    .disabled(!model.busyId.isEmpty)
                }
                Spacer()
                if !model.busyId.isEmpty { ProgressView().controlSize(.small) }
                Button("Cancel") { model.error = ""; done() }
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button {
                    Task { if await model.save(schedule) { done() } }
                } label: { Label("Save", systemImage: "checkmark") }
                    .buttonStyle(SoftButtonStyle(on: true))
                    .disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            if let v = schedule.start { lastStart = v }
            if let v = schedule.end { lastEnd = v }
            lastTemp = schedule.temp ?? (s.tempUnit == "°C" ? 21 : 70)
        }
    }

    private var canSave: Bool {
        if !model.busyId.isEmpty || schedule.name.trimmingCharacters(in: .whitespaces).isEmpty || schedule.days & 127 == 0 { return false }
        return schedule.kind != .charge || schedule.start != nil || schedule.end != nil
    }

    private var placeNote: String {
        if schedule.id == nil || schedule.lat == nil {
            return "The car uses this schedule only where it is now. Park at the place it's for before adding it."
        }
        if let la = schedule.lat, let lo = schedule.lon, let h = s.home, haversine(la, lo, h.lat, h.lon) < 300 {
            return "The car uses this schedule only at home."
        }
        return "The car uses this schedule only at the place it was made for."
    }
}
