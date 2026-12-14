import SwiftUI

struct EditorSheet: View {
    let target: EditTarget

    var body: some View {
        switch target {
        case .client(let c): ClientEditor(draft: c)
        case .project(let p): ProjectEditor(draft: p)
        case .task(let t): TaskEditor(draft: t)
        case .entry(let e): EntryEditor(draft: e)
        }
    }
}

private struct SheetButtons: View {
    let canSave: Bool
    let save: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack {
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") { save(); dismiss() }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
        .padding()
    }
}

private let roundingChoices = [0, 1, 5, 6, 10, 15, 30, 60]

struct ClientEditor: View {
    @EnvironmentObject var store: Store
    @State var draft: Client

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $draft.name)
                TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(3...6)
            }
            .formStyle(.grouped)
            SheetButtons(canSave: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty) { store.upsert(draft) }
        }
        .frame(width: 420)
        .navigationTitle(store.client(draft.id) == nil ? "New Client" : "Edit Client")
    }
}

struct ProjectEditor: View {
    @EnvironmentObject var store: Store
    @State var draft: Project

    private var colorBinding: Binding<Color> {
        Binding(get: { Color(hex: draft.colorHex) }, set: { draft.colorHex = $0.hexString })
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                    Picker("Client", selection: $draft.clientID) {
                        Text("No client").tag(UUID?.none)
                        ForEach(store.sortedClients.filter { $0.teamID == draft.teamID }) { c in Text(c.name).tag(UUID?.some(c.id)) }
                    }
                    HStack {
                        Text("Color")
                        Spacer()
                        ForEach(Color.projectPresets, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Color.primary, lineWidth: draft.colorHex == hex ? 2 : 0))
                                .onTapGesture { draft.colorHex = hex }
                        }
                        ColorPicker("", selection: colorBinding).labelsHidden()
                    }
                }
                Section("Defaults for new and existing tasks") {
                    TextField("Hourly rate (\(store.data.settings.currencyCode))", value: $draft.defaultHourlyRate, format: .number)
                    Picker("Rounding", selection: $draft.defaultRoundingMethod) {
                        ForEach(RoundingMethod.allCases) { m in Text(m.label).tag(m) }
                    }
                    if draft.defaultRoundingMethod != .none {
                        Picker("Round to", selection: $draft.defaultRoundingMinutes) {
                            ForEach(roundingChoices, id: \.self) { m in Text(m == 0 ? "—" : "\(m) min").tag(m) }
                        }
                    }
                }
                Section("Planning") {
                    TextField("Planned hours", value: $draft.plannedHours, format: .number)
                    TextField("Budget (\(store.data.settings.currencyCode))", value: $draft.plannedBudget, format: .number)
                    OptionalDatePicker(title: "Start date", date: $draft.startDate)
                    OptionalDatePicker(title: "Due date", date: $draft.dueDate)
                }
                Section {
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(3...6)
                }
                ProjectTeamSection(draft: $draft, isNew: store.project(draft.id) == nil)
            }
            .formStyle(.grouped)
            SheetButtons(canSave: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty) {
                // A personal client cannot be used by a team project: the team would not have it.
                if draft.teamID != nil, let c = store.client(draft.clientID), c.teamID != draft.teamID { draft.clientID = nil }
                store.upsert(draft)
            }
        }
        .frame(width: 480, height: 640)
    }
}

struct TaskEditor: View {
    @EnvironmentObject var store: Store
    @State var draft: TaskItem

    var body: some View {
        let project = store.project(draft.projectID)
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                    Picker("Project", selection: $draft.projectID) {
                        ForEach(store.allProjectsSorted) { p in Text(p.name).tag(p.id) }
                    }
                    Toggle("Billable", isOn: $draft.billable)
                    Toggle("Completed", isOn: $draft.completed)
                    TagField(tags: $draft.tags)
                    if store.data.settings.focus.enabled {
                        Picker("Focus preset", selection: $draft.focusPresetID) {
                            Text("The one chosen when starting").tag(UUID?.none)
                            ForEach(store.data.settings.focus.presets) { p in Text("\(p.name) (\(p.summary))").tag(UUID?.some(p.id)) }
                        }
                        .help("Focus sessions for this task use this preset")
                    }
                }
                Section("Rate") {
                    Toggle("Use a custom hourly rate", isOn: Binding(
                        get: { draft.hourlyRate != nil },
                        set: { draft.hourlyRate = $0 ? (project?.defaultHourlyRate ?? 0) : nil }
                    ))
                    if draft.hourlyRate != nil {
                        TextField("Hourly rate", value: Binding(
                            get: { draft.hourlyRate ?? 0 },
                            set: { draft.hourlyRate = $0 }
                        ), format: .number)
                    } else {
                        LabeledContent("Project rate", value: store.money(project?.defaultHourlyRate ?? 0))
                    }
                }
                Section("Rounding") {
                    Toggle("Use custom rounding", isOn: Binding(
                        get: { draft.roundingMethod != nil },
                        set: { on in
                            draft.roundingMethod = on ? (project?.defaultRoundingMethod ?? RoundingMethod.none) : nil
                            draft.roundingMinutes = on ? (project?.defaultRoundingMinutes ?? 0) : nil
                        }
                    ))
                    if draft.roundingMethod != nil {
                        Picker("Method", selection: Binding(
                            get: { draft.roundingMethod ?? RoundingMethod.none },
                            set: { draft.roundingMethod = $0 }
                        )) {
                            ForEach(RoundingMethod.allCases) { m in Text(m.label).tag(m) }
                        }
                        Picker("Round to", selection: Binding(
                            get: { draft.roundingMinutes ?? 0 },
                            set: { draft.roundingMinutes = $0 }
                        )) {
                            ForEach(roundingChoices, id: \.self) { m in Text(m == 0 ? "—" : "\(m) min").tag(m) }
                        }
                    }
                }
                Section("Planning") {
                    TextField("Planned hours", value: $draft.plannedHours, format: .number)
                    TextField("Estimated focus intervals", value: $draft.estimatedIntervals, format: .number)
                    OptionalDatePicker(title: "Due date", date: $draft.dueDate)
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(2...5)
                }
            }
            .formStyle(.grouped)
            SheetButtons(canSave: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty) { store.upsert(draft) }
        }
        .frame(width: 460, height: 660)
    }
}

struct EntryEditor: View {
    @EnvironmentObject var store: Store
    @State var draft: TimeEntry
    @State private var running = false
    @State private var endDate = Date()
    @State private var durationText = ""
    @State private var loaded = false

    private var validTask: Bool { store.task(draft.taskID) != nil }
    private var validTimes: Bool { running || endDate >= draft.start }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Task", selection: $draft.taskID) {
                    if !validTask { Text("Choose a task…").tag(draft.taskID) }
                    ForEach(store.taskChoices(including: draft.taskID)) { c in Text(c.label).tag(c.id) }
                }
                DatePicker("Start", selection: $draft.start, displayedComponents: [.date, .hourAndMinute])
                if store.entry(draft.id)?.isRunning == true {
                    Toggle("Timer still running", isOn: $running)
                }
                if !running {
                    DatePicker("End", selection: $endDate, displayedComponents: [.date, .hourAndMinute])
                    HStack {
                        TextField("Duration", text: $durationText, prompt: Text("1:30 or 1.5"))
                            .onSubmit(applyDuration)
                        Button("Set", action: applyDuration)
                    }
                    if !validTimes {
                        Text("End must be after start.").foregroundStyle(.red).readingFont(-2)
                    }
                }
                TextField("Note", text: $draft.note, axis: .vertical).lineLimit(2...5)
                TagField(title: "Session tags", tags: $draft.tags)
                if let team = store.teamID(forTask: draft.taskID), let s = TeamManager.shared.space(team)?.state {
                    Picker("Role", selection: $draft.roleID) {
                        Text("No role").tag(UUID?.none)
                        ForEach(s.roles.values.filter { !$0.archived || $0.id == draft.roleID }.sorted { $0.name < $1.name }) { r in
                            Text(r.name).tag(UUID?.some(r.id))
                        }
                    }
                }
                if let taskTags = store.task(draft.taskID)?.tags, !taskTags.isEmpty {
                    LabeledContent("Task tags", value: taskTags.map { "#" + $0 }.joined(separator: " "))
                }
                TextField("Diary (private, not exported)", text: $draft.diary, axis: .vertical).lineLimit(2...8)
                LabeledContent("Focus rating") { RatingPicker(rating: $draft.rating) }
                Toggle("Billed", isOn: $draft.billed)
                Toggle("Paid", isOn: $draft.paid)
            }
            .formStyle(.grouped)
            SheetButtons(canSave: validTask && validTimes) {
                var e = draft
                e.end = running ? nil : endDate
                if e.paid { e.billed = true }
                store.upsert(e)
            }
        }
        .frame(width: 480)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            running = draft.end == nil
            endDate = draft.end ?? Date()
            updateDurationText()
        }
        .onChange(of: draft.start) { updateDurationText() }
        .onChange(of: endDate) { updateDurationText() }
    }

    private func updateDurationText() {
        durationText = Formatting.duration(endDate.timeIntervalSince(draft.start), format: .hoursMinutes)
    }

    private func applyDuration() {
        if let d = Formatting.parseDuration(durationText) {
            endDate = draft.start.addingTimeInterval(d)
        }
    }
}

struct OptionalDatePicker: View {
    let title: String
    @Binding var date: Date?

    var body: some View {
        HStack {
            Toggle(title, isOn: Binding(
                get: { date != nil },
                set: { date = $0 ? (date ?? Date()) : nil }
            ))
            if date != nil {
                DatePicker("", selection: Binding(get: { date ?? Date() }, set: { date = $0 }), displayedComponents: .date)
                    .labelsHidden()
            }
        }
    }
}
