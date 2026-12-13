import SwiftUI
import UniformTypeIdentifiers

// MARK: Rows to import

/// One session to import, whatever the source (a CSV file or Tyme2).
struct ImportRow: Hashable {
    var client = ""
    var project = ""
    var task = ""
    var start: Date
    var end: Date
    var note = ""
    var billed = false
    var paid = false
    var tags: [String] = []
    var hourlyRate: Double?
    var billable: Bool?
}

struct ImportPlan {
    var clients: [Client] = []
    var projects: [Project] = []
    var tasks: [TaskItem] = []
    var entries: [TimeEntry] = []
    var duplicates = 0
    /// Rows skipped because the same session is already in TimeCraft, shown for review.
    var duplicateRows: [ImportRow] = []

    var summary: String {
        var parts = ["\(entries.count) sessions"]
        if !clients.isEmpty { parts.append("\(clients.count) new clients") }
        if !projects.isEmpty { parts.append("\(projects.count) new projects") }
        if !tasks.isEmpty { parts.append("\(tasks.count) new tasks") }
        if duplicates > 0 { parts.append("\(duplicates) already in TimeCraft (skipped)") }
        return parts.joined(separator: ", ")
    }
}

enum ImportEngine {
    /// Matches clients, projects and tasks by name (ignoring case), creates the missing ones,
    /// and skips sessions that already exist (same task, start and end to the second).
    static func plan(_ rows: [ImportRow], into data: AppData, skipExisting: Bool = true) -> ImportPlan {
        var plan = ImportPlan()
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces).lowercased() }
        var clients = Dictionary(data.clients.map { (key($0.name), $0.id) }, uniquingKeysWith: { a, _ in a })
        var projects = [String: UUID]()   // "client|project"
        for p in data.projects {
            let c = data.clients.first { $0.id == p.clientID }?.name ?? ""
            projects[key(c) + "|" + key(p.name)] = projects[key(c) + "|" + key(p.name)] ?? p.id
        }
        var tasks = [String: UUID]()      // "projectID|task"
        for t in data.tasks { tasks[t.projectID.uuidString + "|" + key(t.name)] = tasks[t.projectID.uuidString + "|" + key(t.name)] ?? t.id }
        // Sessions already in TimeCraft, counted, so each one can absorb one matching row.
        // Rows in the file are never merged with each other: two sessions in the same minute both import.
        var existing = [String: Int]()
        func sig(_ task: UUID, _ s: Date, _ e: Date) -> String {
            "\(task.uuidString)|\(Int(s.timeIntervalSince1970.rounded()))|\(Int(e.timeIntervalSince1970.rounded()))"
        }
        for e in data.entries { if let end = e.end { existing[sig(e.taskID, e.start, end), default: 0] += 1 } }
        var colorIndex = data.projects.count

        for r in rows {
            let clientName = r.client.trimmingCharacters(in: .whitespaces)
            var clientID: UUID?
            if !clientName.isEmpty {
                if let id = clients[key(clientName)] { clientID = id } else {
                    let c = Client(name: clientName)
                    plan.clients.append(c)
                    clients[key(clientName)] = c.id
                    clientID = c.id
                }
            }
            let projectName = r.project.trimmingCharacters(in: .whitespaces).isEmpty ? "Imported" : r.project.trimmingCharacters(in: .whitespaces)
            let pKey = key(clientName) + "|" + key(projectName)
            let projectID: UUID
            if let id = projects[pKey] { projectID = id } else {
                var p = Project(clientID: clientID, name: projectName)
                p.colorHex = Color.projectPresets[colorIndex % Color.projectPresets.count]
                colorIndex += 1
                if let rate = r.hourlyRate { p.defaultHourlyRate = rate }
                plan.projects.append(p)
                projects[pKey] = p.id
                projectID = p.id
            }
            let taskName = r.task.trimmingCharacters(in: .whitespaces).isEmpty ? projectName : r.task.trimmingCharacters(in: .whitespaces)
            let tKey = projectID.uuidString + "|" + key(taskName)
            let taskID: UUID
            if let id = tasks[tKey] { taskID = id } else {
                var t = TaskItem(projectID: projectID, name: taskName, billable: r.billable ?? true)
                if let rate = r.hourlyRate, plan.projects.first(where: { $0.id == projectID })?.defaultHourlyRate != rate {
                    t.hourlyRate = rate
                }
                plan.tasks.append(t)
                tasks[tKey] = t.id
                taskID = t.id
            }
            let s = sig(taskID, r.start, r.end)
            if skipExisting, let n = existing[s], n > 0 {
                existing[s] = n - 1
                plan.duplicates += 1
                plan.duplicateRows.append(r)
                continue
            }
            var e = TimeEntry(taskID: taskID, start: r.start, end: r.end, note: r.note)
            e.billed = r.billed || r.paid
            e.paid = r.paid
            e.tags = r.tags
            plan.entries.append(e)
        }
        return plan
    }

    /// Applies a plan in one change, after a backup. Returns the backup's location.
    @discardableResult
    static func apply(_ plan: ImportPlan, to store: Store) throws -> URL {
        let backup = try store.snapshot()
        var d = store.data
        d.clients += plan.clients
        d.projects += plan.projects
        d.tasks += plan.tasks
        d.entries += plan.entries
        _ = try Store.checkedData(try Store.encoder.encode(d))
        store.data = d
        return backup
    }
}

// MARK: CSV

enum CSV {
    /// RFC 4180 parsing with quotes, doubled quotes and line breaks inside quotes.
    /// The separator (comma, semicolon or tab) is detected from the first line.
    static func parse(_ text: String) -> [[String]] {
        var s = text
        if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        let firstLine = s.prefix { $0 != "\n" && $0 != "\r" && $0 != "\r\n" }
        let seps: [Character] = [",", ";", "\t"]
        let sep = seps.max { a, b in firstLine.filter { $0 == a }.count < firstLine.filter { $0 == b }.count } ?? ","
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(s)
        chars.append("\n")
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if quoted {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(ch) }
            } else if ch == "\"" {
                quoted = true
            } else if ch == sep {
                row.append(field); field = ""
            } else if ch == "\n" || ch == "\r" || ch == "\r\n" {
                if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else { field.append(ch) }
            i += 1
        }
        return rows
    }
}

enum ImportField: String, CaseIterable, Identifiable {
    case ignore = "Ignore"
    case date = "Date"
    case start = "Start (time or date & time)"
    case end = "End (time or date & time)"
    case duration = "Duration"
    case client = "Client / Category"
    case project = "Project"
    case task = "Task"
    case note = "Note"
    case billed = "Billed"
    case paid = "Paid"
    case tags = "Tags"
    case rate = "Hourly rate"
    case billable = "Billable"
    var id: String { rawValue }

    /// Best guess from a column header (TimeCraft, Tyme and common English/Thai names).
    static func guess(_ header: String) -> ImportField {
        let h = header.lowercased().trimmingCharacters(in: .whitespaces)
        func any(_ words: [String]) -> Bool { words.contains { h == $0 || ($0.count >= 5 && h.hasPrefix($0)) } }
        if any(["duration (h:mm)", "duration", "dauer", "ระยะเวลา", "time spent"]) && !h.contains("hours)") { return .duration }
        if any(["date", "day", "datum", "วันที่"]) { return .date }
        if any(["start", "from", "begin", "time start", "timestart", "เริ่ม"]) { return .start }
        if any(["end", "end time", "end date", "to", "stop", "finish", "time end", "timeend", "สิ้นสุด"]) { return .end }
        if any(["client", "customer", "category", "kunde", "ลูกค้า"]) { return .client }
        if any(["project", "projekt", "โปรเจ"]) { return .project }
        if any(["task", "aufgabe", "งาน"]) { return .task }
        if any(["note", "notes", "comment", "description", "บันทึก"]) { return .note }
        if any(["billed", "invoiced"]) { return .billed }
        if any(["paid"]) { return .paid }
        if any(["tags", "tag"]) { return .tags }
        if any(["hourly rate", "rate", "stundensatz"]) { return .rate }
        if any(["billable"]) { return .billable }
        return .ignore
    }
}

enum DateOrder: String, CaseIterable, Identifiable {
    case ymd = "Year-Month-Day", dmy = "Day/Month/Year", mdy = "Month/Day/Year"
    var id: String { rawValue }
}

enum CSVMapper {
    static func formats(_ order: DateOrder) -> [String] {
        let dates: [String]
        switch order {
        case .ymd: dates = ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd"]
        case .dmy: dates = ["dd/MM/yyyy", "d/M/yyyy", "dd.MM.yyyy", "d.M.yyyy", "dd-MM-yyyy", "d MMM yyyy", "dd/MM/yy", "d/M/yy"]
        case .mdy: dates = ["MM/dd/yyyy", "M/d/yyyy", "MM-dd-yyyy", "MMM d, yyyy", "MM/dd/yy", "M/d/yy"]
        }
        let times = ["HH:mm:ss", "HH:mm", "h:mm a", "h:mm:ss a"]
        var out = ["yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"]
        for d in dates { for t in times { out.append(d + " " + t); out.append(d + ", " + t) } }
        return out + dates
    }

    private static func formatter(_ f: String) -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.calendar = Calendar(identifier: .gregorian)   // Thai Macs default to the Buddhist calendar
        df.timeZone = .current
        df.dateFormat = f
        return df
    }

    /// Dates written with Buddhist-era years (2569 = 2026) are moved back 543 years.
    static func fixEra(_ d: Date) -> Date {
        let cal = Calendar(identifier: .gregorian)
        let y = cal.component(.year, from: d)
        return y > 2400 ? (cal.date(byAdding: .year, value: -543, to: d) ?? d) : d
    }

    static func parseDate(_ s: String, order: DateOrder) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        for f in formats(order) { if let d = formatter(f).date(from: t) { return fixEra(d) } }
        return nil
    }

    static func parseTime(_ s: String) -> DateComponents? {
        let t = s.trimmingCharacters(in: .whitespaces)
        for f in ["HH:mm:ss", "HH:mm", "h:mm a", "h:mm:ss a", "H:mm"] {
            if let d = formatter(f).date(from: t) {
                return Calendar(identifier: .gregorian).dateComponents([.hour, .minute, .second], from: d)
            }
        }
        return nil
    }

    static func bool(_ s: String) -> Bool {
        ["yes", "y", "true", "1", "x", "ja", "billed", "paid", "ใช่"].contains(s.trimmingCharacters(in: .whitespaces).lowercased())
    }

    static func number(_ s: String) -> Double? {
        let cleaned = s.filter { "0123456789.,-".contains($0) }
        guard !cleaned.isEmpty else { return nil }
        // "1.234,50" or "1,234.50" or "12,5"
        if let lastComma = cleaned.lastIndex(of: ","), let lastDot = cleaned.lastIndex(of: ".") {
            return lastComma > lastDot
                ? Double(cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "."))
                : Double(cleaned.replacingOccurrences(of: ",", with: ""))
        }
        return Double(cleaned.replacingOccurrences(of: ",", with: "."))
    }

    /// Turns CSV rows into import rows. Returns the rows and a message per unreadable line.
    static func rows(_ table: [[String]], mapping: [ImportField], order: DateOrder, hasHeader: Bool) -> ([ImportRow], [String]) {
        var out: [ImportRow] = []
        var problems: [String] = []
        let cal = Calendar.current
        for (n, cells) in table.enumerated() where !(hasHeader && n == 0) {
            func v(_ f: ImportField) -> String? {
                guard let i = mapping.firstIndex(of: f), i < cells.count else { return nil }
                let s = cells[i].trimmingCharacters(in: .whitespacesAndNewlines)
                return s.isEmpty ? nil : s
            }
            let line = n + 1
            let day = v(.date).flatMap { parseDate($0, order: order) }
            func moment(_ s: String?) -> Date? {
                guard let s else { return nil }
                if let full = parseDate(s, order: order), s.contains(":") || day == nil { return full }
                if let day, let t = parseTime(s) {
                    return cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: t.second ?? 0, of: day)
                }
                return parseDate(s, order: order)
            }
            var start = moment(v(.start))
            var end = moment(v(.end))
            let duration = v(.duration).flatMap { Formatting.parseDuration($0) }
            if start == nil, let day, let duration { start = day; end = day.addingTimeInterval(duration) }
            if let s = start, end == nil, let duration { end = s.addingTimeInterval(duration) }
            if let s = start, let e = end, e < s, e.addingTimeInterval(86400) > s { end = e.addingTimeInterval(86400) } // past midnight
            guard let s = start, let e = end, e >= s else {
                problems.append("Line \(line): no readable start and end or duration")
                continue
            }
            guard e.timeIntervalSince(s) <= 7 * 86400 else {
                problems.append("Line \(line): longer than 7 days, skipped")
                continue
            }
            var r = ImportRow(start: s, end: e)
            r.client = v(.client) ?? ""
            r.project = v(.project) ?? ""
            r.task = v(.task) ?? ""
            r.note = v(.note) ?? ""
            r.billed = v(.billed).map(bool) ?? false
            r.paid = v(.paid).map(bool) ?? false
            r.tags = v(.tags).map { Tags.parse($0.replacingOccurrences(of: ";", with: ",")) } ?? []
            r.hourlyRate = v(.rate).flatMap(number)
            r.billable = v(.billable).map(bool)
            out.append(r)
        }
        return (out, problems)
    }
}

// MARK: Import window

struct ImportView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var fileName = ""
    @State private var table: [[String]] = []
    @State private var mapping: [ImportField] = []
    @State private var hasHeader = true
    @State private var order: DateOrder = .dmy
    @State private var message = ""
    @State private var tyme2Running = false
    @State private var skipExisting = true

    private var parsed: ([ImportRow], [String]) {
        CSVMapper.rows(table, mapping: mapping, order: order, hasHeader: hasHeader)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import time").readingFont(2, bold: true)
            Text("From a CSV file (TimeCraft, Tyme or any spreadsheet), or straight from Tyme 2 if it is installed. Matching clients, projects and tasks are reused by name; sessions already in TimeCraft are skipped. A backup is saved first.")
                .readingFont(-1).foregroundStyle(.secondary)
            HStack {
                Button("Choose CSV File…") { chooseFile() }
                Button(tyme2Running ? "Reading Tyme 2…" : "Import from Tyme 2…") { importFromTyme2() }
                    .disabled(tyme2Running || !Tyme2Reader.isInstalled)
                    .help(Tyme2Reader.isInstalled ? "Reads clients, projects, tasks and sessions from Tyme 2. macOS asks once for permission." : "Tyme 2 is not installed")
                if !fileName.isEmpty { Text(fileName).foregroundStyle(.secondary).lineLimit(1) }
            }
            if !table.isEmpty {
                mappingSection
                previewSection
            }
            if !message.isEmpty { Text(message).foregroundStyle(message.hasPrefix("Imported") ? Color.green : Color.red) }
            Spacer(minLength: 0)
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                let rows = parsed.0
                Button("Import \(rows.count) Sessions…") { runImport(rows) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(rows.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 720, minHeight: 560)
    }

    private var mappingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("First line is a header", isOn: $hasHeader)
                Picker("Dates are written", selection: $order) {
                    ForEach(DateOrder.allCases) { o in Text(o.rawValue).tag(o) }
                }
                .frame(maxWidth: 300)
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array((table.first ?? []).enumerated()), id: \.offset) { i, header in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hasHeader ? header : "Column \(i + 1)").readingFont(-1, bold: true).lineLimit(1)
                            Picker("Column \(i + 1)", selection: Binding(
                                get: { i < mapping.count ? mapping[i] : .ignore },
                                set: { if i < mapping.count { mapping[i] = $0 } }
                            )) {
                                ForEach(ImportField.allCases) { f in Text(f.rawValue).tag(f) }
                            }
                            .labelsHidden()
                            ForEach(table.dropFirst(hasHeader ? 1 : 0).prefix(3).indices, id: \.self) { r in
                                Text(i < table[r].count ? table[r][i] : "").readingFont(-2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(width: 150, alignment: .leading)
                    }
                }
            }
        }
    }

    private var previewSection: some View {
        let (rows, problems) = parsed
        let plan = ImportEngine.plan(rows, into: store.data, skipExisting: skipExisting)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Preview: \(plan.summary)").readingFont(0, bold: true)
            ForEach(rows.prefix(5), id: \.self) { r in
                Text("\(r.start.formatted(date: .abbreviated, time: .shortened)) – \(r.end.formatted(date: .omitted, time: .shortened))  ·  \([r.client, r.project, r.task].filter { !$0.isEmpty }.joined(separator: " › "))  ·  \(r.note)")
                    .readingFont(-1).lineLimit(1)
            }
            if !plan.duplicateRows.isEmpty {
                Text("Already in TimeCraft (same task, start and end to the second), skipped:")
                    .readingFont(-1).foregroundStyle(.secondary)
                ForEach(Array(plan.duplicateRows.prefix(5).enumerated()), id: \.offset) { _, r in
                    Text("\(r.start.formatted(date: .abbreviated, time: .standard)) – \(r.end.formatted(date: .omitted, time: .standard))  ·  \([r.project, r.task].filter { !$0.isEmpty }.joined(separator: " › "))  ·  \(r.note)")
                        .readingFont(-1).lineLimit(1).foregroundStyle(.secondary)
                }
                if plan.duplicateRows.count > 5 { Text("and \(plan.duplicateRows.count - 5) more").readingFont(-1).foregroundStyle(.secondary) }
            }
            if plan.duplicates > 0 || !skipExisting {
                Toggle("Skip sessions already in TimeCraft", isOn: $skipExisting).readingFont(-1)
            }
            if !problems.isEmpty {
                Text("\(problems.count) lines could not be read: " + problems.prefix(3).joined(separator: "; "))
                    .readingFont(-1).foregroundStyle(.orange)
            }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let raw = try? Data(contentsOf: url) else { message = "Could not read the file."; return }
        let text = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .utf16) ?? String(decoding: raw, as: UTF8.self)
        table = CSV.parse(text)
        fileName = url.lastPathComponent
        mapping = (table.first ?? []).map(ImportField.guess)
        hasHeader = mapping.contains { $0 != .ignore }
        if !hasHeader { mapping = Array(repeating: .ignore, count: table.first?.count ?? 0) }
        order = Self.guessOrder(table, mapping: mapping)
        message = table.isEmpty ? "The file is empty." : ""
    }

    /// Picks the date order that reads the most rows.
    static func guessOrder(_ table: [[String]], mapping: [ImportField]) -> DateOrder {
        DateOrder.allCases.max { a, b in
            CSVMapper.rows(table, mapping: mapping, order: a, hasHeader: true).0.count
                < CSVMapper.rows(table, mapping: mapping, order: b, hasHeader: true).0.count
        } ?? .dmy
    }

    private func runImport(_ rows: [ImportRow]) {
        let plan = ImportEngine.plan(rows, into: store.data, skipExisting: skipExisting)
        guard !plan.entries.isEmpty else { message = "Nothing new to import: every session is already in TimeCraft."; return }
        guard confirm("Import \(plan.entries.count) sessions?", plan.summary + ". A backup is saved first, so you can restore it from Settings › Data.", button: "Import") else { return }
        do {
            try ImportEngine.apply(plan, to: store)
            message = "Imported \(plan.summary)."
        } catch {
            message = "Import failed: \(error.localizedDescription)"
        }
    }

    private func importFromTyme2() {
        tyme2Running = true
        message = ""
        Tyme2Reader.read { result in
            tyme2Running = false
            switch result {
            case .success(let rows):
                let plan = ImportEngine.plan(rows, into: store.data, skipExisting: skipExisting)
                fileName = "Tyme 2: \(rows.count) sessions found"
                runImport(rows)
                if plan.entries.isEmpty { message = "Tyme 2 has \(rows.count) sessions; all are already in TimeCraft." }
            case .failure(let error):
                message = error.localizedDescription
            }
        }
    }
}
