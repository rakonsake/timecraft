import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Shows a small floating window after each finished recording, asking for a note
/// and a diary line. Several finished recordings are asked about one after another.
final class DiaryPrompter: NSObject, NSWindowDelegate {
    static let shared = DiaryPrompter()
    private var panel: NSPanel?
    private var queue: [UUID] = []

    func maybePrompt(entryID: UUID) {
        let store = Store.shared
        guard let minimum = store.data.settings.diaryPrompt.minimumSeconds,
              let e = store.entry(entryID), e.rawDuration() >= minimum else { return }
        if !queue.contains(entryID) { queue.append(entryID) }
        // Defer so the stop finishes (and any sheet or menu closes) before the window appears.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel == nil else { return }
            self.showNext()
        }
    }

    private func showNext() {
        guard panel == nil else { return }
        while let id = queue.first {
            queue.removeFirst()
            guard Store.shared.entry(id) != nil else { continue }
            present(id)
            return
        }
    }

    private func present(_ id: UUID) {
        let view = DiaryPromptView(entryID: id, remaining: queue.count) { [weak self] in self?.closeCurrent() }
            .environmentObject(Store.shared)
        let host = NSHostingController(rootView: view)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                        styleMask: [.titled, .closable, .resizable],
                        backing: .buffered, defer: false)
        p.contentViewController = host
        p.title = "Session Diary"
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.delegate = self
        p.center()
        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private func closeCurrent() {
        let p = panel
        panel = nil
        p?.close()
        DispatchQueue.main.async { [weak self] in self?.showNext() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSPanel, w === panel else { return }
        panel = nil
        DispatchQueue.main.async { [weak self] in self?.showNext() }
    }
}

struct RatingPicker: View {
    @Binding var rating: Int?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: (rating ?? 0) >= i ? "star.fill" : "star")
                    .foregroundStyle((rating ?? 0) >= i ? Color.yellow : Color.secondary)
                    .onTapGesture { rating = (rating == i) ? nil : i }
            }
        }
        .help("How focused were you? Click again to clear.")
    }
}

struct DiaryPromptView: View {
    @EnvironmentObject var store: Store
    let entryID: UUID
    let remaining: Int
    let onClose: () -> Void

    @State private var note = ""
    @State private var diary = ""
    @State private var rating: Int?
    @State private var loaded = false

    var body: some View {
        let e = store.entry(entryID)
        VStack(alignment: .leading, spacing: 12) {
            if let e {
                HStack(spacing: 8) {
                    Circle().fill(store.color(forTask: e.taskID)).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.task(e.taskID)?.name ?? "—").readingFont(0, bold: true)
                        Text("\(store.projectName(forTask: e.taskID)) · \(e.start.formatted(date: .omitted, time: .shortened))–\((e.end ?? Date()).formatted(date: .omitted, time: .shortened)) · \(store.fmt(e.rawDuration()))")
                            .readingFont(-2).foregroundStyle(.secondary)
                    }
                }
            }
            Text("What did you work on?").readingFont(-1, bold: true)
            TextField("Shown in time entries and exports", text: $note, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
            Text("Diary: how did it go?").readingFont(-1, bold: true)
            TextEditor(text: $diary)
                .readingFont(0)
                .frame(minHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            Text("Excluded from report CSV and JSON. Included in backups and diary exports. Check Sync settings for sharing.")
                .readingFont(-2).foregroundStyle(.secondary)
            HStack {
                Text("Focus")
                RatingPicker(rating: $rating)
                Spacer()
                if remaining > 0 { Text("\(remaining) more").readingFont(-2).foregroundStyle(.secondary) }
                Button("Skip") { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    store.updateEntry(entryID) {
                        $0.note = note
                        $0.diary = diary
                        $0.rating = rating
                    }
                    onClose()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .readingFont().frame(minWidth: 480, minHeight: 420)
        .onAppear {
            guard !loaded, let e else { return }
            loaded = true
            note = e.note
            diary = e.diary
            rating = e.rating
        }
    }
}

// MARK: - Diary screen

enum DiaryGrouping: String, CaseIterable, Identifiable {
    case day = "Day"
    case client = "Client"
    case project = "Project"
    case task = "Task"
    var id: String { rawValue }
}

struct DiaryView: View {
    @EnvironmentObject var store: Store
    @State private var filter: EntryFilter = {
        var f = EntryFilter()
        f.range.preset = .last30
        return f
    }()
    @State private var grouping: DiaryGrouping = .day
    @State private var search = ""
    @State private var onlyWritten = false
    @State private var minRating = 0
    @State private var editing: EditTarget?

    private struct DiaryGroup: Identifiable {
        let id: String
        let title: String
        let color: Color?
        let sortKey: String
        var entries: [TimeEntry]
    }

    private func filteredEntries() -> [TimeEntry] {
        store.filteredEntries(filter).filter { e in
            guard !e.isRunning else { return false }
            if onlyWritten && e.note.isEmpty && e.diary.isEmpty { return false }
            if minRating > 0 && (e.rating ?? 0) < minRating { return false }
            guard !search.isEmpty else { return true }
            return e.note.localizedCaseInsensitiveContains(search)
                || e.diary.localizedCaseInsensitiveContains(search)
                || (store.task(e.taskID)?.name.localizedCaseInsensitiveContains(search) ?? false)
                || store.projectName(forTask: e.taskID).localizedCaseInsensitiveContains(search)
                || store.clientName(forTask: e.taskID).localizedCaseInsensitiveContains(search)
        }
    }

    private func groups(_ items: [TimeEntry]) -> [DiaryGroup] {
        let cal = Calendar.current
        let keyFmt = DateFormatter()
        keyFmt.dateFormat = "yyyy-MM-dd"
        var dict: [String: DiaryGroup] = [:]
        for e in items {
            let t = store.task(e.taskID)
            let p = store.project(t?.projectID)
            let c = store.client(p?.clientID)
            let g: DiaryGroup
            switch grouping {
            case .day:
                let day = cal.startOfDay(for: e.start)
                let k = keyFmt.string(from: day)
                g = DiaryGroup(id: k, title: day.formatted(date: .complete, time: .omitted), color: nil, sortKey: k, entries: [])
            case .client:
                let k = c?.id.uuidString ?? "none"
                let name = c?.name ?? "No client"
                g = DiaryGroup(id: k, title: name, color: nil, sortKey: name.lowercased(), entries: [])
            case .project:
                let k = p?.id.uuidString ?? "none"
                let name = [c?.name, p?.name].compactMap { $0 }.joined(separator: " › ")
                g = DiaryGroup(id: k, title: name, color: Color(hex: p?.colorHex ?? "#888888"), sortKey: name.lowercased(), entries: [])
            case .task:
                let k = t?.id.uuidString ?? "none"
                let name = [c?.name, p?.name, t?.name].compactMap { $0 }.joined(separator: " › ")
                g = DiaryGroup(id: k, title: name, color: Color(hex: p?.colorHex ?? "#888888"), sortKey: name.lowercased(), entries: [])
            }
            var existing = dict[g.id] ?? g
            existing.entries.append(e)
            dict[g.id] = existing
        }
        var result = dict.values.map { g -> DiaryGroup in
            var g = g
            // Newest first inside a client/project/task group; in time order within a day.
            g.entries.sort { grouping == .day ? $0.start < $1.start : $0.start > $1.start }
            return g
        }
        result.sort { grouping == .day ? $0.sortKey > $1.sortKey : $0.sortKey < $1.sortKey }
        return result
    }

    var body: some View {
        let items = filteredEntries()
        let list = groups(items)
        VStack(spacing: 0) {
            FilterBar(filter: $filter)
            HStack(spacing: 12) {
                Picker("Group by", selection: $grouping) {
                    ForEach(DiaryGrouping.allCases) { g in Text(g.rawValue).tag(g) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(minWidth: 200, maxWidth: 300)
                .help("Group by")
                Toggle("Only with writing", isOn: $onlyWritten).fixedSize()
                Picker("Rating", selection: $minRating) {
                    Text("Any rating").tag(0)
                    ForEach(1...5, id: \.self) { r in Text("\(String(repeating: "★", count: r)) or more").tag(r) }
                }
                .labelsHidden()
                .frame(minWidth: 100, maxWidth: 140)
                .help("Focus rating")
                Toggle("Non-billable", isOn: $filter.includeNonBillable)
                    .fixedSize()
                    .help("Include non-billable tasks")
                Spacer(minLength: 0)
                Button {
                    exportMarkdown(items)
                } label: {
                    Label("Export Diary…", systemImage: "square.and.arrow.up")
                }
                .disabled(items.isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            Divider()
            if list.isEmpty {
                Text(store.data.entries.isEmpty
                     ? "No sessions here yet. When you stop a timer, TimeCraft asks how it went, and your answers collect here."
                     : "No sessions match these filters.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(list) { g in
                        Section {
                            ForEach(g.entries) { e in
                                DiaryRow(entry: e, showDate: grouping != .day)
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: 2) { editing = .entry(e) }
                                    .contextMenu { Button("Edit…") { editing = .entry(e) } }
                            }
                        } header: {
                            HStack(spacing: 6) {
                                if let c = g.color { Circle().fill(c).frame(width: 9, height: 9) }
                                Text(g.title).readingFont(0, bold: true)
                                Spacer()
                                Text("\(g.entries.count) \(g.entries.count == 1 ? "session" : "sessions") · \(store.fmt(g.entries.reduce(0) { $0 + $1.rawDuration() }))")
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("\(items.count) \(items.count == 1 ? "session" : "sessions")")
                Spacer()
                Text("Total \(store.fmt(items.reduce(0) { $0 + $1.rawDuration() }))").monospacedDigit()
            }
            .readingFont(-1)
            .foregroundStyle(.secondary)
            .padding(8)
        }
        .navigationTitle("Diary")
        .searchable(text: $search, placement: .toolbar, prompt: "Search diary")
        .sheet(item: $editing) { target in
            EditorSheet(target: target).environmentObject(store)
        }
    }

    private func exportMarkdown(_ items: [TimeEntry]) {
        let cal = Calendar.current
        let byDay = Dictionary(grouping: items) { cal.startOfDay(for: $0.start) }
        var md = "# Work diary\n\n"
        for day in byDay.keys.sorted() {
            md += "## \(day.formatted(date: .complete, time: .omitted))\n\n"
            for e in (byDay[day] ?? []).sorted(by: { $0.start < $1.start }) {
                let time = "\(e.start.formatted(date: .omitted, time: .shortened))–\((e.end ?? e.start).formatted(date: .omitted, time: .shortened))"
                let stars = e.rating.map { " " + String(repeating: "★", count: $0) } ?? ""
                md += "### \(time) · \(store.projectName(forTask: e.taskID)) › \(store.task(e.taskID)?.name ?? "—") (\(store.fmt(e.rawDuration())))\(stars)\n\n"
                if !e.note.isEmpty { md += "**Worked on:** \(e.note)\n\n" }
                if !e.diary.isEmpty { md += "\(e.diary)\n\n" }
            }
        }
        FileSaver.save(Data(md.utf8), suggestedName: "TimeCraft-diary-\(filter.range.fileLabel).md",
                       type: UTType(filenameExtension: "md") ?? .plainText)
    }
}

private struct DiaryRow: View {
    @EnvironmentObject var store: Store
    let entry: TimeEntry
    var showDate = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(store.color(forTask: entry.taskID)).frame(width: 9, height: 9).padding(.top, 5)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    if showDate {
                        Text(entry.start.formatted(date: .abbreviated, time: .omitted))
                            .foregroundStyle(.secondary)
                    }
                    Text("\(entry.start.formatted(date: .omitted, time: .shortened))–\((entry.end ?? entry.start).formatted(date: .omitted, time: .shortened))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Text("\(store.projectName(forTask: entry.taskID)) › \(store.task(entry.taskID)?.name ?? "—")")
                        .fontWeight(.medium)
                    Spacer()
                    if let r = entry.rating {
                        Text(String(repeating: "★", count: r)).foregroundStyle(.yellow)
                    }
                    Text(store.fmt(entry.rawDuration())).monospacedDigit().foregroundStyle(.secondary)
                }
                if !entry.note.isEmpty {
                    Text(entry.note).fontWeight(.semibold)
                }
                if !entry.diary.isEmpty {
                    Text(entry.diary).foregroundStyle(Color.primary.opacity(0.85))
                }
                if entry.note.isEmpty && entry.diary.isEmpty {
                    Text("No notes").readingFont(-2).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 3)
    }
}
