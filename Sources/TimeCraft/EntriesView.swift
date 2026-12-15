import SwiftUI

enum RangePreset: String, CaseIterable, Identifiable {
    case today = "Today"
    case yesterday = "Yesterday"
    case thisWeek = "This Week"
    case lastWeek = "Last Week"
    case thisMonth = "This Month"
    case lastMonth = "Last Month"
    case last30 = "Last 30 Days"
    case thisYear = "This Year"
    case all = "All Time"
    case custom = "Custom"
    var id: String { rawValue }
}

struct RangeSelection {
    var preset: RangePreset = .thisWeek
    var customStart = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
    var customEnd = Date()

    var interval: DateInterval? {
        let cal = Calendar.current
        let now = Date()
        func shifted(_ c: Calendar.Component, _ v: Int) -> Date { cal.date(byAdding: c, value: v, to: now) ?? now }
        switch preset {
        case .today: return cal.dateInterval(of: .day, for: now)
        case .yesterday: return cal.dateInterval(of: .day, for: shifted(.day, -1))
        case .thisWeek: return cal.dateInterval(of: .weekOfYear, for: now)
        case .lastWeek: return cal.dateInterval(of: .weekOfYear, for: shifted(.weekOfYear, -1))
        case .thisMonth: return cal.dateInterval(of: .month, for: now)
        case .lastMonth: return cal.dateInterval(of: .month, for: shifted(.month, -1))
        case .thisYear: return cal.dateInterval(of: .year, for: now)
        case .last30:
            let s = cal.startOfDay(for: shifted(.day, -29))
            let e = cal.dateInterval(of: .day, for: now)?.end ?? now
            return DateInterval(start: s, end: e)
        case .all: return nil
        case .custom:
            let s = cal.startOfDay(for: customStart)
            let e = cal.dateInterval(of: .day, for: customEnd)?.end ?? customEnd
            return DateInterval(start: s, end: max(s, e))
        }
    }

    var fileLabel: String {
        guard let i = interval else { return "all-time" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "\(f.string(from: i.start))_to_\(f.string(from: i.end.addingTimeInterval(-1)))"
    }
}

enum BillingFilter: String, CaseIterable, Identifiable {
    case all = "Any billing status"
    case unbilled = "Unbilled"
    case billed = "Billed, not paid"
    case paid = "Paid"
    var id: String { rawValue }

    func matches(_ e: TimeEntry) -> Bool {
        switch self {
        case .all: return true
        case .unbilled: return !e.billed && !e.paid
        case .billed: return e.billed && !e.paid
        case .paid: return e.paid
        }
    }
}

struct EntryFilter {
    var range = RangeSelection()
    var clientID: UUID?
    var projectID: UUID?
    var billing: BillingFilter = .all
    var includeNonBillable = true
    var taskID: UUID?
    var tag: String?
    /// Smart search text (see SmartQuery).
    var query = ""
    /// The Diary searches diary text too; other lists do not.
    var searchDiary = false
    /// Personal, one team, or everything (shown only when this Mac is in a team).
    var source: SourceFilter = .all
    var isNarrowed: Bool { source != .all || clientID != nil || projectID != nil || taskID != nil || tag != nil || !query.isEmpty || billing != .all || !includeNonBillable }
}

extension Store {
    func filteredEntries(_ f: EntryFilter, includeOverlaps: Bool = false) -> [TimeEntry] {
        let range = f.range.interval
        let query = SmartQuery(f.query)
        return data.entries.filter { e in
            if let range {
                guard e.start < range.end, e.start >= range.start || (includeOverlaps && (e.end ?? Date()) > range.start) else { return false }
            }
            guard let t = task(e.taskID) else { return false }
            if f.source != .all && !matches(e, source: f.source) { return false }
            if let pid = f.projectID, t.projectID != pid { return false }
            if let cid = f.clientID, project(t.projectID)?.clientID != cid { return false }
            if !f.includeNonBillable && !t.billable { return false }
            if let tid = f.taskID, e.taskID != tid { return false }
            if let tag = f.tag, !tags(for: e).contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { return false }
            guard f.billing.matches(e) else { return false }
            return query.isEmpty || matches(e, query, includeDiary: f.searchDiary)
        }
        .sorted { $0.start > $1.start }
    }
}

struct FilterBar: View {
    @EnvironmentObject var store: Store
    @Binding var filter: EntryFilter
    var showBilling = true
    var showSearch = true
    /// Optional controls placed at the end of the second row (for example the Diary's options).
    var extra: AnyView = AnyView(EmptyView())

    var body: some View {
        // Pickers shrink with the window instead of forcing it wider (labels hidden; the
        // options name themselves: "This Week", "All Clients", "All Projects"...).
        VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
            Picker("Period", selection: $filter.range.preset) {
                ForEach(RangePreset.allCases) { p in Text(p.rawValue).tag(p) }
            }
            .labelsHidden()
            .frame(minWidth: 100, maxWidth: 160)
            .help("Period")
            if filter.range.preset == .custom {
                DatePicker("From", selection: $filter.range.customStart, displayedComponents: .date)
                    .labelsHidden()
                Text("–")
                DatePicker("To", selection: $filter.range.customEnd, displayedComponents: .date)
                    .labelsHidden()
            }
            if !TeamManager.shared.spaces.isEmpty {
                Picker("Source", selection: $filter.source) {
                    Text("All Sources").tag(SourceFilter.all)
                    Text("Personal").tag(SourceFilter.personal)
                    ForEach(TeamManager.shared.spaces) { s in Text(s.name).tag(SourceFilter.team(s.id)) }
                }
                .labelsHidden()
                .frame(minWidth: 90, maxWidth: 150)
                .help("Source")
            }
            Picker("Client", selection: $filter.clientID) {
                Text("All Clients").tag(UUID?.none)
                ForEach(store.sortedClients) { c in Text(c.name).tag(UUID?.some(c.id)) }
            }
            .labelsHidden()
            .frame(minWidth: 90, maxWidth: 170)
            .help("Client")
            Picker("Project", selection: $filter.projectID) {
                Text("All Projects").tag(UUID?.none)
                ForEach(store.allProjectsSorted.filter { filter.clientID == nil || $0.clientID == filter.clientID }) { p in
                    Text(p.name).tag(UUID?.some(p.id))
                }
            }
            .labelsHidden()
            .frame(minWidth: 90, maxWidth: 170)
            .help("Project")
            Picker("Task", selection: $filter.taskID) {
                Text("All Tasks").tag(UUID?.none)
                ForEach(store.data.tasks.filter { t in
                    (filter.projectID == nil || t.projectID == filter.projectID)
                        && (filter.clientID == nil || store.project(t.projectID)?.clientID == filter.clientID)
                }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { t in
                    Text(t.name).tag(UUID?.some(t.id))
                }
            }
            .labelsHidden()
            .frame(minWidth: 80, maxWidth: 160)
            .help("Task")
            let tags = store.allTags
            if !tags.isEmpty {
                Picker("Tag", selection: $filter.tag) {
                    Text("All Tags").tag(String?.none)
                    ForEach(tags, id: \.self) { t in Text("#" + t).tag(String?.some(t)) }
                }
                .labelsHidden()
                .frame(minWidth: 70, maxWidth: 140)
                .help("Tag")
            }
            if showBilling {
                Picker("Billing", selection: $filter.billing) {
                    ForEach(BillingFilter.allCases) { b in Text(b.rawValue).tag(b) }
                }
                .labelsHidden()
                .frame(minWidth: 90, maxWidth: 170)
                .help("Billing status")
            }
            Spacer(minLength: 0)
        }
        HStack(spacing: 8) {
            if showSearch {
                SmartSearchField(text: $filter.query, prompt: filter.searchDiary ? "Search diary (#tag, >1h …)" : "Search (#tag, project:, >1h …)")
                    .frame(minWidth: 160, maxWidth: 360)
            }
            if filter.isNarrowed {
                Button("Clear") {
                    filter.clientID = nil; filter.projectID = nil; filter.taskID = nil
                    filter.tag = nil; filter.query = ""; filter.billing = .all; filter.includeNonBillable = true
                }
                .buttonStyle(.borderless)
                .help("Clear all filters except the period")
            }
            Spacer(minLength: 0)
            extra
        }
        }
        .padding(10)
        .onChange(of: filter.clientID) {
            if let pid = filter.projectID, store.project(pid)?.clientID != filter.clientID, filter.clientID != nil {
                filter.projectID = nil
            }
            if let tid = filter.taskID, filter.clientID != nil, store.project(store.task(tid)?.projectID)?.clientID != filter.clientID {
                filter.taskID = nil
            }
        }
        .onChange(of: filter.projectID) {
            if let tid = filter.taskID, filter.projectID != nil, store.task(tid)?.projectID != filter.projectID {
                filter.taskID = nil
            }
        }
    }
}

struct EntriesView: View {
    @EnvironmentObject var store: Store
    @State private var filter = EntryFilter()
    @State private var selection = Set<UUID>()
    @State private var editing: EditTarget?
    @State private var showImport = false

    private let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        let rows = store.filteredEntries(filter)
        VStack(spacing: 0) {
            FilterBar(filter: $filter)
            Divider()
            Table(rows, selection: $selection) {
                TableColumn("Date") { e in
                    Text(e.start.formatted(date: .abbreviated, time: .omitted)).lineLimit(1)
                }
                .width(min: 80, ideal: 110)
                TableColumn("Time") { e in
                    Text("\(timeFmt.string(from: e.start)) – \(e.end.map { timeFmt.string(from: $0) } ?? "running")")
                        .lineLimit(1)
                }
                .width(min: 90, ideal: 120)
                TableColumn("Duration") { e in
                    Text(store.fmt(store.duration(e))).monospacedDigit()
                }
                .width(min: 50, ideal: 70)
                TableColumn("Project") { e in
                    HStack(spacing: 6) {
                        Circle().fill(store.color(forTask: e.taskID)).frame(width: 8, height: 8)
                        Text(store.projectName(forTask: e.taskID))
                    }
                }
                .width(min: 80, ideal: 140)
                TableColumn("Task") { e in Text(store.task(e.taskID)?.name ?? "—").lineLimit(1) }
                    .width(min: 80, ideal: 140)
                TableColumn("Note") { e in Text(e.note).lineLimit(1).help(e.note) }
                    .width(min: 60, ideal: 160)
                TableColumn("Tags") { e in
                    Text(store.tags(for: e).map { "#" + $0 }.joined(separator: " ")).lineLimit(1).foregroundStyle(.secondary)
                }
                .width(min: 40, ideal: 90)
                TableColumn("Amount") { e in
                    Text(store.isBillable(e) ? store.money(store.amount(e)) : "—").monospacedDigit()
                }
                .width(min: 70, ideal: 90)
                TableColumn("Status") { e in StatusBadge(entry: e) }
                    .width(min: 60, ideal: 70)
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                if ids.count == 1, let id = ids.first, let e = store.entry(id) {
                    Button("Edit…") { editing = .entry(e) }
                    if e.isRunning { Button("Stop Timer") { TimerControl.stop(entryID: id) } }
                    Button("Duplicate") {
                        var copy = e
                        copy.id = UUID()
                        copy.billed = false
                        copy.paid = false
                        if copy.end == nil { copy.end = Date() }
                        store.upsert(copy)
                    }
                }
                billingButtons(ids)
                Divider()
                Button("Delete \(ids.count == 1 ? "Entry" : "\(ids.count) Entries")…") { delete(ids) }
            } primaryAction: { ids in
                if let id = ids.first, let e = store.entry(id) { editing = .entry(e) }
            }
            .onDeleteCommand { delete(selection) }
            Divider()
            footer(rows)
        }
        .navigationTitle("Time Entries")
        .toolbar {
            ToolbarItemGroup {
                Menu {
                    billingButtons(selection)
                } label: {
                    Label("Mark As", systemImage: "checkmark.seal")
                }
                .disabled(selection.isEmpty)
                .help("Mark selected entries as billed or paid")
                Button {
                    delete(selection)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(selection.isEmpty)
                .help("Delete selected entries")
                Button {
                    if let tid = defaultTaskID() { editing = .entry(TimeEntry.manual(taskID: tid)) }
                } label: {
                    Label("Add Entry", systemImage: "plus")
                }
                .disabled(defaultTaskID() == nil)
                .help("Add a time entry by hand")
                Button {
                    showImport = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
                .help("Import sessions from a CSV file")
            }
        }
        .sheet(item: $editing) { target in
            EditorSheet(target: target).environmentObject(store)
        }
        .sheet(isPresented: $showImport) { ImportView().environmentObject(store) }
    }

    @ViewBuilder
    private func billingButtons(_ ids: Set<UUID>) -> some View {
        Button("Mark as Unbilled") { store.updateEntries(ids) { $0.billed = false; $0.paid = false } }
        Button("Mark as Billed") { store.updateEntries(ids) { $0.billed = true; $0.paid = false } }
        Button("Mark as Paid") { store.updateEntries(ids) { $0.billed = true; $0.paid = true } }
    }

    private func footer(_ rows: [TimeEntry]) -> some View {
        let total = rows.reduce(0) { $0 + store.duration($1) }
        let billable = rows.filter { store.isBillable($0) }.reduce(0) { $0 + store.duration($1) }
        let amount = rows.reduce(0) { $0 + store.amount($1) }
        return HStack {
            Text(selection.isEmpty ? "\(rows.count) \(rows.count == 1 ? "entry" : "entries")" : "\(selection.count) of \(rows.count) selected")
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Text("Total \(store.fmt(total))  ·  Billable \(store.fmt(billable))  ·  \(store.money(amount))")
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.head)
        }
        .readingFont(-1)
        .foregroundStyle(.secondary)
        .padding(8)
    }

    private func defaultTaskID() -> UUID? {
        if let last = store.data.lastTaskID, store.task(last) != nil { return last }
        return store.taskChoices().first?.id
    }

    private func delete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if confirm("Delete \(ids.count) time \(ids.count == 1 ? "entry" : "entries")?", "This cannot be undone.") {
            store.deleteEntries(ids)
            selection.subtract(ids)
        }
    }
}

struct StatusBadge: View {
    let entry: TimeEntry

    private var text: String {
        if entry.isRunning { return "Running" }
        if entry.paid { return "Paid" }
        if entry.billed { return "Billed" }
        return "Open"
    }

    private var color: Color {
        if entry.isRunning { return .red }
        if entry.paid { return .green }
        if entry.billed { return .blue }
        return .secondary
    }

    var body: some View {
        Text(text)
            .readingFont(-2)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
