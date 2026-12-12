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
}

extension Store {
    func filteredEntries(_ f: EntryFilter, includeOverlaps: Bool = false) -> [TimeEntry] {
        let range = f.range.interval
        return data.entries.filter { e in
            if let range {
                guard e.start < range.end, e.start >= range.start || (includeOverlaps && (e.end ?? Date()) > range.start) else { return false }
            }
            guard let t = task(e.taskID) else { return false }
            if let pid = f.projectID, t.projectID != pid { return false }
            if let cid = f.clientID, project(t.projectID)?.clientID != cid { return false }
            if !f.includeNonBillable && !t.billable { return false }
            return f.billing.matches(e)
        }
        .sorted { $0.start > $1.start }
    }
}

struct FilterBar: View {
    @EnvironmentObject var store: Store
    @Binding var filter: EntryFilter
    var showBilling = true

    var body: some View {
        // Pickers shrink with the window instead of forcing it wider (labels hidden; the
        // options name themselves: "This Week", "All Clients", "All Projects"...).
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
        .padding(10)
        .onChange(of: filter.clientID) {
            if let pid = filter.projectID, store.project(pid)?.clientID != filter.clientID, filter.clientID != nil {
                filter.projectID = nil
            }
        }
    }
}

struct EntriesView: View {
    @EnvironmentObject var store: Store
    @State private var filter = EntryFilter()
    @State private var selection = Set<UUID>()
    @State private var editing: EditTarget?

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
            }
        }
        .sheet(item: $editing) { target in
            EditorSheet(target: target).environmentObject(store)
        }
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
