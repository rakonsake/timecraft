import SwiftUI
import Charts
import UniformTypeIdentifiers

enum ReportGrouping: String, CaseIterable, Identifiable {
    case client = "Client"
    case project = "Project"
    case task = "Task"
    case day = "Day"
    case role = "Role"
    case source = "Source"
    var id: String { rawValue }
    /// Role and Source only mean something once this Mac is in a team.
    static var available: [ReportGrouping] {
        TeamManager.shared.spaces.isEmpty ? [.client, .project, .task, .day] : allCases
    }
}

struct ReportRow: Identifiable {
    let id: String
    let name: String
    let color: Color
    var duration: TimeInterval = 0
    var billableDuration: TimeInterval = 0
    var amount: Double = 0
    var unbilledAmount: Double = 0
    var sortKey: String = ""
}

struct DayTotal: Identifiable {
    let day: Date
    let hours: Double
    var id: Date { day }
}

struct ReportsView: View {
    @EnvironmentObject var store: Store
    @State private var filter: EntryFilter = {
        var f = EntryFilter()
        f.range.preset = .thisMonth
        return f
    }()
    @State private var grouping: ReportGrouping = .project
    @State private var markExportedBilled = false
    /// nil = choose Day/Month/Year from the period length
    @State private var bucketChoice: ChartBucket?

    var body: some View {
        let sessions = store.filteredEntries(filter, includeOverlaps: true)
        let entries = store.reportDays(sessions, within: filter.range.interval)
        let originals = store.filteredEntries(filter)
        let rows = buildRows(entries)
        VStack(spacing: 0) {
            FilterBar(filter: $filter)
            ScrollView(.horizontal) { HStack(spacing: 12) {
                Picker("Group by", selection: $grouping) {
                    ForEach(ReportGrouping.available) { g in Text(g.rawValue).tag(g) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(minWidth: 200, maxWidth: 320)
                .help("Group by")
                Toggle("Non-billable", isOn: $filter.includeNonBillable)
                    .fixedSize()
                    .help("Include non-billable tasks")
                Spacer(minLength: 0)
                Toggle("Mark exported as billed", isOn: $markExportedBilled)
                    .fixedSize()
                Menu("Export") {
                    Button("Time Entries as CSV…") { export(originals, json: false) }.disabled(originals.isEmpty)
                    Button("Time Entries as JSON…") { export(originals, json: true) }.disabled(originals.isEmpty)
                    Button("Summary as CSV…") { exportSummary(rows) }
                    Divider()
                    Button("Report as PDF…") { exportPDF(originals) }
                }
                .frame(width: 100)
                .disabled(entries.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10) }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summaryTiles(entries)
                    if sessions.contains(where: { session in
                        guard let end = session.end else { return false }
                        return !Calendar.current.isDate(session.start, inSameDayAs: end)
                    }) {
                        Text("Summaries split overnight time. Entry exports and billing use whole sessions by start date.").readingFont(-2)
                    }
                    ReviewList(entries: sessions)
                    distribution(entries)
                    groupTable(rows)
                }
                .padding(16)
            }
        }
        .navigationTitle("Reports")
    }

    // MARK: Pieces

    private func summaryTiles(_ entries: [TimeEntry]) -> some View {
        let total = entries.reduce(0) { $0 + store.duration($1) }
        let billable = entries.filter { store.isBillable($0) }.reduce(0) { $0 + store.duration($1) }
        let amount = entries.reduce(0) { $0 + store.amount($1) }
        let unbilled = entries.filter { !$0.billed && !$0.paid }.reduce(0) { $0 + store.amount($1) }
        let days = Set(entries.map { Calendar.current.startOfDay(for: $0.start) }).count
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
            Tile(title: "Total time", value: store.fmt(total))
            Tile(title: "Billable", value: store.fmt(billable))
            Tile(title: "Non-billable", value: store.fmt(total - billable))
            Tile(title: "Revenue", value: store.money(amount))
            Tile(title: "Unbilled", value: store.money(unbilled))
            Tile(title: "Avg. per worked day", value: days > 0 ? store.fmt(total / Double(days)) : "—")
        }
    }

    @ViewBuilder
    private func distribution(_ entries: [TimeEntry]) -> some View {
        let slices = ChartData.slices(entries, by: grouping, store: store)
        if !slices.isEmpty {
            let bucket = bucketChoice ?? ChartData.defaultBucket(for: filter.range.interval, entries: entries)
            VStack(alignment: .leading, spacing: 14) {
                Text("Time by \(grouping == .day ? "project" : grouping.rawValue.lowercased())").readingFont(0, bold: true)
                DistributionPie(slices: slices)
                HStack {
                    Text("Over time").readingFont(0, bold: true)
                    Spacer()
                    Picker("Per", selection: Binding(
                        get: { bucket },
                        set: { bucketChoice = $0 }
                    )) {
                        ForEach(ChartBucket.allCases) { b in Text("Per \(b.rawValue.lowercased())").tag(b) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 260)
                }
                DistributionBars(points: ChartData.bars(entries, by: grouping, bucket: bucket, store: store), bucket: bucket)
                Text("Colours come from each project. Point at the chart to see details.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
        }
    }

    private func groupTable(_ rows: [ReportRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(grouping.rawValue).frame(maxWidth: .infinity, alignment: .leading)
                Text("Time").frame(width: 90, alignment: .trailing)
                Text("Billable").frame(width: 90, alignment: .trailing)
                Text("Revenue").frame(width: 110, alignment: .trailing)
                Text("Unbilled").frame(width: 110, alignment: .trailing)
            }
            .readingFont(-2, bold: true)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
            Divider()
            if rows.isEmpty {
                Text("No time recorded in this period.").foregroundStyle(.secondary).padding(.vertical, 20)
            }
            ForEach(rows) { r in
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(r.color).frame(width: 8, height: 8)
                        Text(r.name)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(store.fmt(r.duration)).frame(width: 90, alignment: .trailing)
                    Text(store.fmt(r.billableDuration)).frame(width: 90, alignment: .trailing)
                    Text(store.money(r.amount)).frame(width: 110, alignment: .trailing)
                    Text(store.money(r.unbilledAmount)).frame(width: 110, alignment: .trailing)
                }
                .monospacedDigit()
                .padding(.vertical, 5)
                Divider()
            }
        }
    }

    // MARK: Data

    private func dayTotals(_ entries: [TimeEntry]) -> [DayTotal] {
        var byDay: [Date: TimeInterval] = [:]
        for e in entries {
            byDay[Calendar.current.startOfDay(for: e.start), default: 0] += store.duration(e)
        }
        return byDay.map { DayTotal(day: $0.key, hours: $0.value / 3600) }.sorted { $0.day < $1.day }
    }

    private func buildRows(_ entries: [TimeEntry]) -> [ReportRow] {
        var rows: [String: ReportRow] = [:]
        let dayFmt = DateFormatter()
        dayFmt.dateStyle = .medium
        let keyFmt = DateFormatter()
        keyFmt.dateFormat = "yyyy-MM-dd"
        for e in entries {
            guard let t = store.task(e.taskID) else { continue }
            let p = store.project(t.projectID)
            let c = store.client(p?.clientID)
            let key: String
            let name: String
            let color: Color
            var sortKey: String
            switch grouping {
            case .client:
                key = c?.id.uuidString ?? "none"
                name = c?.name ?? "No client"
                color = .gray
                sortKey = name.lowercased()
            case .project:
                key = p?.id.uuidString ?? "none"
                name = [c?.name, p?.name].compactMap { $0 }.joined(separator: " › ")
                color = Color(hex: p?.colorHex ?? "#888888")
                sortKey = name.lowercased()
            case .task:
                key = t.id.uuidString
                name = [c?.name, p?.name, t.name].compactMap { $0 }.joined(separator: " › ")
                color = Color(hex: p?.colorHex ?? "#888888")
                sortKey = name.lowercased()
            case .day:
                let day = Calendar.current.startOfDay(for: e.start)
                key = keyFmt.string(from: day)
                name = dayFmt.string(from: day)
                color = .accentColor
                sortKey = key
            case .role:
                let r = store.roleSlice(for: e)
                key = r.id
                name = r.name
                color = r.color
                sortKey = r.name.lowercased()
            case .source:
                let r = store.sourceSlice(for: e)
                key = r.id
                name = r.name
                color = r.color
                sortKey = (r.id == "personal" ? "0" : "1") + name.lowercased()
            }
            var row = rows[key] ?? ReportRow(id: key, name: name, color: color, sortKey: sortKey)
            let d = store.duration(e)
            let a = store.amount(e)
            row.duration += d
            if t.billable { row.billableDuration += d }
            row.amount += a
            if !e.billed && !e.paid { row.unbilledAmount += a }
            rows[key] = row
        }
        let sorted = rows.values.sorted { $0.sortKey < $1.sortKey }
        return grouping == .day ? sorted.reversed() : sorted
    }

    // MARK: Export

    private func export(_ entries: [TimeEntry], json: Bool) {
        let chronological = entries.sorted { $0.start < $1.start }
        let name = "TimeCraft-entries-\(filter.range.fileLabel)"
        let saved = json
            ? FileSaver.save(Exporter.json(chronological, store: store), suggestedName: "\(name).json", type: .json)
            : FileSaver.save(Exporter.csv(chronological, store: store), suggestedName: "\(name).csv", type: .commaSeparatedText)
        // Only mark entries as billed when the export file was really written.
        if saved && markExportedBilled {
            store.updateEntries(Set(entries.filter { !$0.isRunning }.map(\.id))) { $0.billed = true }
        }
    }

    private func exportPDF(_ entries: [TimeEntry]) {
        let start = filter.range.interval?.start ?? entries.map(\.start).min() ?? Date()
        let end = filter.range.interval?.end ?? Date()
        let interval = DateInterval(start: start, end: max(start, end))
        let title = filter.range.preset == .custom || filter.range.preset == .all
            ? "Time report" : "Time report · \(filter.range.preset.rawValue)"
        let doc = ReviewDocument(title: title, interval: interval, previous: nil, includeDiary: false, forPrint: true, baseFilter: filter)
            .environmentObject(store)
        if let data = PDFMaker.make(doc) {
            FileSaver.save(data, suggestedName: "TimeCraft-report-\(filter.range.fileLabel).pdf", type: .pdf)
        }
    }

    private func exportSummary(_ rows: [ReportRow]) {
        var lines = [[grouping.rawValue, "Hours", "Billable Hours", "Revenue", "Unbilled"].map(Exporter.csvField).joined(separator: ",")]
        for r in rows {
            lines.append([r.name,
                          String(format: "%.2f", r.duration / 3600),
                          String(format: "%.2f", r.billableDuration / 3600),
                          String(format: "%.2f", r.amount),
                          String(format: "%.2f", r.unbilledAmount)].map(Exporter.csvField).joined(separator: ","))
        }
        let data = Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
        FileSaver.save(data, suggestedName: "TimeCraft-summary-\(filter.range.fileLabel).csv", type: .commaSeparatedText)
    }
}

struct Tile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).readingFont(-2).foregroundStyle(.secondary)
            Text(value).readingFont(3, bold: true, digits: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

enum Exporter {
    static func csvField(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func csv(_ entries: [TimeEntry], store: Store) -> Data {
        let header = ["Date", "Start", "End", "Duration (h:mm)", "Duration (hours)", "Client", "Project", "Task",
                      "Billable", "Hourly Rate", "Amount", "Currency", "Billed", "Paid", "Note", "Tags"]
        var lines = [header.map(csvField).joined(separator: ",")]
        for e in entries {
            let t = store.task(e.taskID)
            let d = store.duration(e)
            let fields: [String] = [
                dateFmt.string(from: e.start),
                timeFmt.string(from: e.start),
                e.end.map { timeFmt.string(from: $0) } ?? "",
                Formatting.duration(d, format: .hoursMinutes),
                String(format: "%.2f", d / 3600),
                store.clientName(forTask: e.taskID),
                store.projectName(forTask: e.taskID),
                t?.name ?? "",
                (t?.billable ?? false) ? "yes" : "no",
                t.map { String(format: "%.2f", store.rate(for: $0)) } ?? "",
                String(format: "%.2f", store.amount(e)),
                store.data.settings.currencyCode,
                e.billed ? "yes" : "no",
                e.paid ? "yes" : "no",
                e.note,
                Tags.text(store.tags(for: e))
            ]
            lines.append(fields.map(csvField).joined(separator: ","))
        }
        // UTF-8 BOM so Excel and Numbers read accented and Thai text correctly.
        return Data("\u{FEFF}".utf8) + Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }

    struct Row: Encodable {
        let id: UUID
        let start: Date
        let end: Date?
        let durationSeconds: Int
        let client: String
        let project: String
        let task: String
        let billable: Bool
        let hourlyRate: Double
        let amount: Double
        let currency: String
        let billed: Bool
        let paid: Bool
        let note: String
        let tags: [String]
    }

    static func json(_ entries: [TimeEntry], store: Store) -> Data {
        let rows = entries.map { e -> Row in
            let t = store.task(e.taskID)
            return Row(id: e.id, start: e.start, end: e.end,
                       durationSeconds: Int(store.duration(e)),
                       client: store.clientName(forTask: e.taskID),
                       project: store.projectName(forTask: e.taskID),
                       task: t?.name ?? "",
                       billable: t?.billable ?? false,
                       hourlyRate: t.map { store.rate(for: $0) } ?? 0,
                       amount: store.amount(e),
                       currency: store.data.settings.currencyCode,
                       billed: e.billed, paid: e.paid, note: e.note, tags: store.tags(for: e))
        }
        return (try? Store.encoder.encode(rows)) ?? Data()
    }
}

extension Store {
    /// Split only for summaries. Allocate the original rounded total proportionally.
    func reportDays(_ sessions: [TimeEntry], within range: DateInterval?, now: Date = Date()) -> [TimeEntry] {
        var result = [TimeEntry]()
        for session in sessions {
            let end = session.end ?? now
            var cursor = max(session.start, range?.start ?? session.start)
            let limit = min(end, range?.end ?? end)
            guard cursor < limit else { continue }
            let ratio = duration(session, now: now) / end.timeIntervalSince(session.start)
            while cursor < limit {
                guard let day = Calendar.current.dateInterval(of: .day, for: cursor), day.end > cursor else { break }
                var part = session
                part.start = cursor
                cursor = min(limit, day.end)
                part.end = cursor
                part.reportSeconds = cursor.timeIntervalSince(part.start) * ratio
                result.append(part)
            }
        }
        return result
    }
}
