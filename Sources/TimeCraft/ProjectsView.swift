import SwiftUI

enum EditTarget: Identifiable {
    case client(Client)
    case project(Project)
    case task(TaskItem)
    case entry(TimeEntry)

    var id: UUID {
        switch self {
        case .client(let c): return c.id
        case .project(let p): return p.id
        case .task(let t): return t.id
        case .entry(let e): return e.id
        }
    }
}

struct ProjectsView: View {
    @EnvironmentObject var store: Store
    @State private var collapsed: Set<UUID> = []
    @State private var editing: EditTarget?
    @State private var showCompleted = false
    @State private var search = ""

    private struct ClientGroup: Identifiable {
        let id: String
        let client: Client?
        let projects: [Project]
    }

    private var groups: [ClientGroup] {
        var result: [ClientGroup] = []
        let projects = store.activeProjects.filter(matches)
        for c in store.sortedClients {
            let ps = projects.filter { $0.clientID == c.id }
            if !ps.isEmpty || search.isEmpty {
                result.append(ClientGroup(id: c.id.uuidString, client: c, projects: ps))
            }
        }
        let loose = projects.filter { p in p.clientID == nil || store.client(p.clientID) == nil }
        if !loose.isEmpty {
            result.append(ClientGroup(id: "none", client: nil, projects: loose))
        }
        return result
    }

    private func matches(_ p: Project) -> Bool {
        guard !search.isEmpty else { return true }
        if p.name.localizedCaseInsensitiveContains(search) { return true }
        if store.client(p.clientID)?.name.localizedCaseInsensitiveContains(search) == true { return true }
        return store.tasks(for: p.id).contains { taskMatches($0) }
    }

    /// Task name or a tag ("#meeting" or "meeting").
    private func taskMatches(_ t: TaskItem) -> Bool {
        let q = search.hasPrefix("#") ? String(search.dropFirst()) : search
        return t.name.localizedCaseInsensitiveContains(q) || t.tags.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    private func visibleTasks(_ p: Project) -> [TaskItem] {
        store.tasks(for: p.id).filter { t in
            (showCompleted || !t.completed || store.runningEntry(for: t.id) != nil) &&
            (search.isEmpty || p.name.localizedCaseInsensitiveContains(search) || taskMatches(t))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            RunningTimersBar()
            if store.activeProjects.isEmpty && store.data.clients.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(groups) { g in
                        Section {
                            if g.projects.isEmpty {
                                Text("No projects yet").foregroundStyle(.secondary).readingFont(-1)
                            }
                            ForEach(g.projects) { p in projectGroup(p) }
                        } header: {
                            clientHeader(g.client)
                        }
                    }
                }
            }
        }
        .navigationTitle("Projects")
        .searchable(text: $search, placement: .toolbar, prompt: "Search projects & tasks")
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $showCompleted) {
                    Label("Show Completed Tasks", systemImage: "checkmark.circle")
                }
                .help("Show completed tasks")
                Toggle(isOn: $store.data.settings.showRevenue) {
                    Label("Show Revenue", systemImage: "dollarsign.circle")
                }
                .help("Show revenue next to hours")
                FocusStartOptions()
                Menu {
                    Button("New Client…") { editing = .client(Client(name: "")) }
                    Button("New Project…") { editing = .project(Project(name: "")) }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Add a client or project")
            }
        }
        .sheet(item: $editing) { target in
            EditorSheet(target: target).environmentObject(store)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.badge.checkmark").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("Start by adding a client or a project").readingFont(3)
            Text("Projects hold tasks. Press play on a task to start its timer.").foregroundStyle(.secondary)
            HStack {
                Button("New Client…") { editing = .client(Client(name: "")) }
                Button("New Project…") { editing = .project(Project(name: "")) }.buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func clientHeader(_ c: Client?) -> some View {
        HStack {
            Text(c?.name ?? "No client").readingFont(0, bold: true)
            Spacer()
            if let c {
                Button {
                    editing = .project(Project(clientID: c.id, name: ""))
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Add a project for \(c.name)")
            }
        }
        .contextMenu {
            if let c {
                Button("New Project for \(c.name)…") { editing = .project(Project(clientID: c.id, name: "")) }
                Button("Edit Client…") { editing = .client(c) }
                Divider()
                Button("Delete Client…") {
                    if confirm("Delete client “\(c.name)”?", "Its projects are kept and moved to “No client”.") {
                        store.deleteClient(c.id)
                    }
                }
            }
        }
    }

    private func projectGroup(_ p: Project) -> some View {
        DisclosureGroup(isExpanded: Binding(
            get: { !collapsed.contains(p.id) || !search.isEmpty },
            set: { open in if open { collapsed.remove(p.id) } else { collapsed.insert(p.id) } }
        )) {
            ForEach(visibleTasks(p)) { t in
                TaskRow(task: t,
                        onEdit: { editing = .task(t) },
                        onAddEntry: { editing = .entry(TimeEntry.manual(taskID: t.id)) })
            }
            if TeamManager.canChangeTasks(project: p) {
                Button {
                    editing = .task(TaskItem(projectID: p.id, name: ""))
                } label: {
                    Label("Add Task", systemImage: "plus").readingFont(-1)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
        } label: {
            ProjectRow(project: p)
                .contextMenu {
                    // Team projects: the team's permissions decide; changes made anyway would be undone at the next sync.
                    let canChange = TeamManager.canChange(project: p)
                    Button("Add Task…") { editing = .task(TaskItem(projectID: p.id, name: "")) }
                        .disabled(!TeamManager.canChangeTasks(project: p))
                    Button("Edit Project…") { editing = .project(p) }
                        .disabled(!canChange)
                    Divider()
                    Button("Archive Project") { store.setArchived(p.id, true) }
                        .disabled(!canChange)
                    Button("Delete Project…") {
                        let n = store.entryCount(projectID: p.id)
                        if confirm("Delete project “\(p.name)”?", "All its tasks and \(n) time entries will be deleted. This cannot be undone.") {
                            store.deleteProject(p.id)
                        }
                    }
                    .disabled(!canChange)
                }
        }
    }
}

struct ProjectRow: View {
    @EnvironmentObject var store: Store
    let project: Project

    var body: some View {
        let totals = store.totals(projectID: project.id)
        HStack(spacing: 8) {
            Circle().fill(Color(hex: project.colorHex)).frame(width: 12, height: 12)
            Text(project.name).fontWeight(.medium)
            if let due = project.dueDate {
                Text("due \(due.formatted(date: .abbreviated, time: .omitted))")
                    .readingFont(-2)
                    .foregroundStyle(due < Date() ? Color.red : Color.secondary)
            }
            Spacer()
            if let planned = project.plannedHours, planned > 0 {
                BudgetGauge(used: totals.duration / 3600, planned: planned, label: "\(String(format: "%.0f", planned)) h planned")
            }
            if let budget = project.plannedBudget, budget > 0 {
                BudgetGauge(used: totals.amount, planned: budget, label: "budget \(store.money(budget))")
            }
            Text(store.fmt(totals.duration)).monospacedDigit().foregroundStyle(.secondary)
            if store.data.settings.showRevenue {
                Text(store.money(totals.amount)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(minWidth: 80, alignment: .trailing)
            }
        }
    }
}

struct BudgetGauge: View {
    let used: Double
    let planned: Double
    let label: String

    var body: some View {
        let ratio = planned > 0 ? used / planned : 0
        ProgressView(value: min(1, ratio))
            .tint(ratio > 1 ? .red : (ratio > 0.8 ? .orange : .green))
            .frame(width: 60)
            .help("\(Int((ratio * 100).rounded()))% of \(label)")
    }
}

struct TaskRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock
    let task: TaskItem
    let onEdit: () -> Void
    let onAddEntry: () -> Void

    @EnvironmentObject var focus: FocusEngine

    private var startHelp: String {
        let f = store.data.settings.focus
        return f.enabled && f.focusOnStart ? "Start timer with focus: \(f.selectedPreset.name) (\(f.selectedPreset.summary))" : "Start timer"
    }

    var body: some View {
        let running = store.runningEntry(for: task.id)
        let active = TimerControl.isActive(taskID: task.id)
        let inFocus = focus.isActive && focus.taskID == task.id
        let total = store.totalDuration(taskID: task.id)
        HStack(spacing: 8) {
            Button {
                TimerControl.toggle(taskID: task.id)
            } label: {
                Image(systemName: active ? "stop.circle.fill" : "play.circle.fill")
                    .readingFont(6)
                    .foregroundStyle(active ? Color.red : Color.accentColor)
            }
            .buttonStyle(.borderless)
            .help(active ? (inFocus ? "Stop timer and end focus session" : "Stop timer") : startHelp)
            .accessibilityLabel(active ? "Stop \(task.name)" : "Start \(task.name)")

            VStack(alignment: .leading, spacing: 1) {
                Text(task.name)
                    .strikethrough(task.completed)
                    .foregroundStyle(task.completed ? Color.secondary : Color.primary)
                HStack(spacing: 6) {
                    if !task.tags.isEmpty { Text(task.tags.map { "#" + $0 }.joined(separator: " ")) }
                    if !task.billable { Text("Non-billable") }
                    if task.billable && store.data.settings.showRevenue {
                        Text("\(store.money(store.rate(for: task)))/h")
                    }
                    if let planned = task.plannedHours, planned > 0 {
                        Text("\(String(format: "%.1f", total / 3600)) of \(String(format: "%.1f", planned)) h")
                            .foregroundStyle(total / 3600 > planned ? Color.red : Color.secondary)
                    }
                    let focusDone = store.completedFocusCount(taskID: task.id)
                    if focusDone > 0 || (task.estimatedIntervals ?? 0) > 0 {
                        Label(task.estimatedIntervals.map { "\(focusDone)/\($0)" } ?? "\(focusDone)", systemImage: "timer")
                    }
                }
                .readingFont(-2)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if inFocus, let phase = focus.phase {
                Label("\(phase.title) \(countdownString(focus.remaining(now: clock.now)))\(focus.isPaused ? " ⏸" : "")",
                      systemImage: phase.icon)
                    .monospacedDigit()
                    .foregroundStyle(phase == .work ? Color.accentColor : Color.green)
            }
            if let r = running {
                Text(store.fmt(r.rawDuration(now: clock.now), seconds: true))
                    .monospacedDigit()
                    .foregroundStyle(.red)
            }
            Text(store.fmt(total))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 60, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .contextMenu {
            if active {
                Button(inFocus ? "Stop Timer and End Focus" : "Stop Timer") { TimerControl.toggle(taskID: task.id) }
            } else {
                Button("Start Without Focus") { TimerControl.start(taskID: task.id, withFocus: false) }
                Menu("Start With Focus") {
                    ForEach(store.data.settings.focus.presets) { p in
                        Button("\(p.name) (\(p.summary))") { TimerControl.start(taskID: task.id, withFocus: true, presetID: p.id) }
                    }
                }
            }
            Button("Add Time Entry…", action: onAddEntry)
            Button("Edit Task…", action: onEdit)
            Button(task.completed ? "Mark as Incomplete" : "Mark as Complete") {
                var t = task
                t.completed.toggle()
                if t.completed, let r = running { TimerControl.stop(entryID: r.id) }
                store.upsert(t)
            }
            Divider()
            Button("Delete Task…") {
                let n = store.data.entries.filter { $0.taskID == task.id }.count
                if confirm("Delete task “\(task.name)”?", "Its \(n) time entries will be deleted. This cannot be undone.") {
                    store.deleteTask(task.id)
                }
            }
        }
    }
}

struct ArchiveView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let archived = store.allProjectsSorted.filter(\.archived)
        Group {
            if archived.isEmpty {
                Text("No archived projects. Archive a project from its right-click menu.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(archived) { p in
                    HStack {
                        Circle().fill(Color(hex: p.colorHex)).frame(width: 10, height: 10)
                        VStack(alignment: .leading) {
                            Text(p.name)
                            Text(store.client(p.clientID)?.name ?? "No client").readingFont(-2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        let t = store.totals(projectID: p.id)
                        Text(store.fmt(t.duration)).monospacedDigit().foregroundStyle(.secondary)
                        Text(store.money(t.amount)).monospacedDigit().foregroundStyle(.secondary)
                        Button("Restore") { store.setArchived(p.id, false) }
                    }
                    .contextMenu {
                        Button("Restore Project") { store.setArchived(p.id, false) }
                        Button("Delete Project…") {
                            if confirm("Delete project “\(p.name)”?", "All its tasks and time entries will be deleted. This cannot be undone.") {
                                store.deleteProject(p.id)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Archive")
    }
}
