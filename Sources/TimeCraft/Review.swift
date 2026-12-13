import SwiftUI
import Charts
import UniformTypeIdentifiers

enum ReviewPeriod: String, CaseIterable, Identifiable {
    case week = "Week", month = "Month"
    var id: String { rawValue }
    var component: Calendar.Component { self == .week ? .weekOfYear : .month }
}

/// Weekly or monthly review: what you did, how it compares with the period before,
/// where focus went, and your notes. Exports as a PDF.
struct ReviewView: View {
    @EnvironmentObject var store: Store
    @State private var period: ReviewPeriod = .week
    @State private var anchor = Date()
    @State private var includeDiary = false
    @State private var message = ""

    private var interval: DateInterval {
        Calendar.current.dateInterval(of: period.component, for: anchor) ?? DateInterval(start: anchor, duration: 86400)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Period", selection: $period) {
                    ForEach(ReviewPeriod.allCases) { p in Text(p.rawValue).tag(p) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous \(period.rawValue.lowercased())")
                    .keyboardShortcut("[", modifiers: .command)
                Button("This \(period.rawValue)") { anchor = Date() }
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next \(period.rawValue.lowercased())")
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(interval.end > Date())
                Spacer()
                Toggle("Include diary in PDF", isOn: $includeDiary).fixedSize()
                Button { exportPDF() } label: { Label("Export PDF…", systemImage: "doc.richtext") }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }
            .padding(10)
            if !message.isEmpty { Text(message).readingFont(-1).foregroundStyle(.secondary).padding(.bottom, 6) }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ReviewDocument(title: title, interval: interval, previous: previousInterval, includeDiary: true, forPrint: false)
                    FocusInsights(interval: interval)
                }
                .padding(20)
                .frame(maxWidth: 900, alignment: .leading)
            }
        }
        .navigationTitle("Review")
    }

    private var title: String {
        let i = interval
        switch period {
        case .week:
            return "Week of \(i.start.formatted(date: .long, time: .omitted))"
        case .month:
            return i.start.formatted(.dateTime.month(.wide).year())
        }
    }

    private var previousInterval: DateInterval? {
        Calendar.current.date(byAdding: period.component, value: -1, to: interval.start)
            .flatMap { Calendar.current.dateInterval(of: period.component, for: $0) }
    }

    private func shift(_ n: Int) {
        anchor = Calendar.current.date(byAdding: period.component, value: n, to: anchor) ?? anchor
    }

    private func exportPDF() {
        let doc = ReviewDocument(title: title, interval: interval, previous: previousInterval, includeDiary: includeDiary, forPrint: true)
            .environmentObject(store)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.dateFormat = "yyyy-MM-dd"
        let name = "TimeCraft-\(period.rawValue.lowercased())-review-\(fmt.string(from: interval.start)).pdf"
        if let data = PDFMaker.make(doc), FileSaver.save(data, suggestedName: name, type: .pdf) {
            message = "Saved \(name)."
        }
    }
}

/// The review content. Used on screen and, with forPrint, for the PDF.
struct ReviewDocument: View {
    @EnvironmentObject var store: Store
    let title: String
    let interval: DateInterval
    let previous: DateInterval?
    let includeDiary: Bool
    let forPrint: Bool
    /// Client, project, tag and search filters to apply (the period comes from `interval`).
    var baseFilter = EntryFilter()

    private func entries(in i: DateInterval) -> [TimeEntry] {
        var f = baseFilter
        f.range.preset = .custom
        f.range.customStart = i.start
        f.range.customEnd = i.end.addingTimeInterval(-1)
        return store.reportDays(store.filteredEntries(f, includeOverlaps: true), within: i)
    }

    /// With a narrowing filter, focus figures count only intervals that recorded matching sessions.
    private var focusScope: Set<UUID>? {
        guard baseFilter.isNarrowed else { return nil }
        var f = baseFilter
        f.range.preset = .custom
        f.range.customStart = interval.start
        f.range.customEnd = interval.end.addingTimeInterval(-1)
        return Set(store.filteredEntries(f, includeOverlaps: true).map(\.id))
    }

    var body: some View {
        let now = entries(in: interval)
        let before = previous.map { entries(in: $0) } ?? []
        let total = now.reduce(0) { $0 + store.duration($1) }
        let prevTotal = before.reduce(0) { $0 + store.duration($1) }
        let billable = now.filter { store.isBillable($0) }.reduce(0) { $0 + store.duration($1) }
        let revenue = now.reduce(0) { $0 + store.amount($1) }
        let prevRevenue = before.reduce(0) { $0 + store.amount($1) }
        let days = Set(now.map { Calendar.current.startOfDay(for: $0.start) }).count
        let stats = FocusStats(store: store, interval: interval, onlyEntries: focusScope)

        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(forPrint ? .system(size: 22, weight: .bold) : .title2.bold())
                Text("\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \(interval.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))")
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: forPrint ? 3 : 4), spacing: 10) {
                Tile(title: "Total time" + change(total, prevTotal), value: store.fmt(total))
                Tile(title: "Billable", value: store.fmt(billable))
                if store.data.settings.showRevenue { Tile(title: "Revenue" + change(revenue, prevRevenue), value: store.money(revenue)) }
                Tile(title: "Days worked", value: "\(days)")
                Tile(title: "Avg. per worked day", value: days > 0 ? store.fmt(total / Double(days)) : "—")
                Tile(title: "Focus intervals", value: "\(stats.completed)")
            }
            if now.isEmpty {
                Text("No time recorded in this period.").foregroundStyle(.secondary)
            } else {
                Text("Where the time went").font(.headline)
                projectBars(now, total: total)
                Text("Day by day").font(.headline)
                dayChart(now)
                tagTable(now)
                sessionList(now)
            }
        }
        .readingFontIf(!forPrint)
        .frame(width: forPrint ? PDFMaker.contentWidth : nil, alignment: .leading)
        .foregroundStyle(forPrint ? Color.black : Color.primary)
    }

    private func change(_ now: Double, _ before: Double) -> String {
        guard previous != nil, before > 0 else { return "" }
        let pct = Int(((now - before) / before * 100).rounded())
        return pct == 0 ? " (same as before)" : " (\(pct > 0 ? "+" : "")\(pct) % vs previous)"
    }

    private func projectBars(_ entries: [TimeEntry], total: TimeInterval) -> some View {
        var byProject: [UUID: TimeInterval] = [:]
        for e in entries { if let p = store.task(e.taskID)?.projectID { byProject[p, default: 0] += store.duration(e) } }
        let rows = byProject.sorted { $0.value > $1.value }.prefix(10)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows), id: \.key) { pid, secs in
                let p = store.project(pid)
                HStack(spacing: 8) {
                    Text(p?.name ?? "—").frame(width: 170, alignment: .leading).lineLimit(1)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(hex: p?.colorHex ?? "#888888"))
                            .frame(width: max(2, g.size.width * secs / max(total, 1)))
                    }
                    .frame(height: 12)
                    Text(store.fmt(secs)).monospacedDigit().frame(width: 70, alignment: .trailing)
                    Text("\(Int((secs / max(total, 1) * 100).rounded())) %").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func dayChart(_ entries: [TimeEntry]) -> some View {
        let points = ChartData.bars(entries, by: .project, bucket: .day, store: store)
        return DistributionBars(points: points, bucket: .day)
            .frame(height: 180)
    }

    private func tagTotals(_ entries: [TimeEntry]) -> [String: TimeInterval] {
        var byTag: [String: TimeInterval] = [:]
        for e in entries { for t in store.tags(for: e) { byTag[t, default: 0] += store.duration(e) } }
        return byTag
    }

    @ViewBuilder
    private func tagTable(_ entries: [TimeEntry]) -> some View {
        let byTag = tagTotals(entries)
        if !byTag.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("By tag").font(.headline)
                Text("A session with several tags counts toward each of them.").font(.caption).foregroundStyle(.secondary)
                ForEach(byTag.sorted { $0.value > $1.value }, id: \.key) { tag, secs in
                    HStack {
                        Text("#" + tag)
                        Spacer()
                        Text(store.fmt(secs)).monospacedDigit()
                    }
                    .frame(maxWidth: 360)
                }
            }
        }
    }

    @ViewBuilder
    private func sessionList(_ entries: [TimeEntry]) -> some View {
        let written = entries.filter { !$0.note.isEmpty || (includeDiary && !$0.diary.isEmpty) }
        // Split overnight sessions appear twice in daily totals; list each session once.
        let unique = Dictionary(grouping: written, by: \.id).compactMap { $0.value.first }.sorted { $0.start < $1.start }
        if !unique.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(includeDiary ? "Notes and diary" : "Notes").font(.headline)
                ForEach(unique) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(e.start.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
                            Text("· " + [store.projectName(forTask: e.taskID), store.task(e.taskID)?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " › "))
                            if let r = e.rating { Text(String(repeating: "★", count: r)).foregroundStyle(.orange) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        if !e.note.isEmpty { Text(e.note) }
                        if includeDiary && !e.diary.isEmpty { Text(e.diary).italic() }
                    }
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder func readingFontIf(_ on: Bool) -> some View {
        if on { self.readingFont() } else { self.font(.system(size: 11)) }
    }
}

/// Renders a SwiftUI view into an A4 PDF, splitting it across pages.
enum PDFMaker {
    static let pageSize = CGSize(width: 595, height: 842)   // A4 in points
    static let margin: CGFloat = 40
    static var contentWidth: CGFloat { pageSize.width - margin * 2 }

    @MainActor
    static func make<V: View>(_ view: V) -> Data? {
        let renderer = ImageRenderer(content: view.padding(0).background(Color.white).environment(\.colorScheme, .light))
        renderer.proposedSize = ProposedViewSize(width: contentWidth, height: nil)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(origin: .zero, size: pageSize)
        guard let pdf = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextCreator as String: "TimeCraft"] as CFDictionary) else { return nil }
        renderer.render { size, draw in
            let usable = pageSize.height - margin * 2
            let pages = max(1, Int(ceil(size.height / usable)))
            for page in 0..<pages {
                pdf.beginPDFPage(nil)
                pdf.saveGState()
                // Clip to the page's content area, then move the long view up by the pages already printed.
                pdf.clip(to: CGRect(x: margin, y: margin, width: contentWidth, height: usable))
                let offset = CGFloat(page) * usable
                pdf.translateBy(x: margin, y: margin + usable - size.height + offset)
                draw(pdf)
                pdf.restoreGState()
                pdf.endPDFPage()
            }
        }
        pdf.closePDF()
        return data as Data
    }
}
