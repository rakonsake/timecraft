import Foundation
import AppKit
import SwiftUI

/// Ticks once a second so live timers redraw, without redrawing the whole store.
final class Clock: ObservableObject {
    static let shared = Clock()
    @Published var now = Date()
    private var timer: Timer?

    private init() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.now = Date()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

final class Store: ObservableObject {
    static let shared = Store()

    @Published var data: AppData {
        didSet {
            rebuildIndexes()
            scheduleSave()
        }
    }
    @Published var lastError: String?
    /// Called after a running timer is stopped and kept (used for the diary popup).
    var onEntryFinished: ((UUID) -> Void)?
    /// Called after every successful save (the sync engine writes the changes to the sync folder).
    var onSaved: (() -> Void)?
    /// True when data.json existed but could not be read. Sync must not push in this state,
    /// or the empty data would be sent out as deletions to other Macs.
    @Published private(set) var loadFailed = false

    let folderURL: URL
    let fileURL: URL
    let backupsURL: URL

    private(set) var clientByID: [UUID: Client] = [:]
    private(set) var projectByID: [UUID: Project] = [:]
    private(set) var taskByID: [UUID: TaskItem] = [:]
    private var saveWork: DispatchWorkItem?

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {
        let folder = AppPaths.supportFolder
        folderURL = folder
        fileURL = folder.appendingPathComponent("data.json")
        backupsURL = folder.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: backupsURL, withIntermediateDirectories: true)

        var loaded = AppData()
        var loadError: String?
        if FileManager.default.fileExists(atPath: fileURL.path)
            || FileManager.default.fileExists(atPath: folder.appendingPathComponent("sync-state.json").path)
            || ((try? FileManager.default.contentsOfDirectory(atPath: backupsURL.path)) ?? []).contains(where: { $0.hasSuffix(".json") }) {
            do {
                let raw = try Data(contentsOf: fileURL)
                loaded = try Self.checkedData(raw)
            } catch {
                // Never lose data: keep the unreadable file aside before starting fresh.
                let bad = folder.appendingPathComponent("data-unreadable-\(Int(Date().timeIntervalSince1970)).json")
                let copied = (try? FileManager.default.copyItem(at: fileURL, to: bad)) != nil
                loadError = !copied ? "Data missing or unreadable. Saving and sync paused. Restore a backup." : "Your data file could not be read. A copy was kept at \(bad.path)."
            }
        }
        if loadError == nil {
            // Team records are kept per team (Support/teams/<id>/mine.json) and joined in here.
            for slice in TeamManager.localSlices() { loaded = Self.merge(slice, into: loaded) }
        }
        data = loaded
        lastError = loadError
        loadFailed = loadError != nil
        rebuildIndexes()
        guard !loadFailed else { return }
        pruneOrphanFocusIntervals()
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            do { try Self.encoder.encode(data).write(to: fileURL, options: .withoutOverwriting) }
            catch {
                loadFailed = true
                lastError = "Could not create data file: " + error.localizedDescription
                return
            }
        }
        backupIfNeeded()
    }

    // MARK: Persistence

    private func rebuildIndexes() {
        clientByID = Dictionary(data.clients.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        projectByID = Dictionary(data.projects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        taskByID = Dictionary(data.tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func saveNow() {
        guard !loadFailed else { return }
        saveWork?.cancel()
        saveWork = nil
        do {
            let raw = try Store.encoder.encode(Self.personal(data))
            try raw.write(to: fileURL, options: .atomic)
            try TeamManager.saveSlices(data)
            onSaved?()
        } catch {
            lastError = "Could not save: \(error.localizedDescription)"
        }
    }

    func backupFiles() -> [URL] { Self.backupFiles(in: backupsURL) }

    static func backupFiles(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Keeps the newest 30 backups. Safe to call from any thread, and twice at once.
    static func pruneBackups(in folder: URL) {
        for old in backupFiles(in: folder).dropFirst(30) {
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.removeItem(at: old.deletingPathExtension().appendingPathExtension("files"))
        }
    }

    private static let backupQueue = DispatchQueue(label: "local.timecraft.backup", qos: .utility)
    @Published private(set) var backupRunning = false

    /// Backs up at most every 8 hours, keeping the newest 30 copies. Runs in the background
    /// so copying and checking large attachments never freezes the window.
    func backupIfNeeded() {
        if let newest = backupFiles().first,
           let date = (try? newest.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           Date().timeIntervalSince(date) < 8 * 3600 {
            return
        }
        backupInBackground()
    }

    func backupInBackground() {
        guard !loadFailed, !backupRunning else { return }
        backupRunning = true
        let snapshotData = data, root = folderURL, backups = backupsURL
        Self.backupQueue.async {
            let result = Result { try Store.writeSnapshot(snapshotData, from: root, into: backups) }
            Store.pruneBackups(in: backups)
            DispatchQueue.main.async {
                self.backupRunning = false
                switch result {
                case .success(let r): self.reportSkipped(r.skipped)
                case .failure(let error): self.lastError = "Backup failed: " + error.localizedDescription
                }
            }
        }
    }

    /// Synchronous backup, for steps that must not go ahead without one (connecting sync).
    @discardableResult
    func backupNow() -> Bool {
        guard !loadFailed else { return false }
        do {
            try snapshot()
            Self.pruneBackups(in: backupsURL)
            return true
        } catch {
            lastError = "Backup failed: " + error.localizedDescription
            return false
        }
    }

    func restore(from url: URL) throws {
        let raw = try Data(contentsOf: url)
        let restored = try Self.checkedData(raw)
        if !loadFailed { try snapshot() }
        try recoverFiles(for: restored, from: url)
        try raw.write(to: fileURL, options: .atomic)
        // A backup restores personal records only: team records come from the team folders.
        var merged = Self.personal(restored)
        for team in Set(data.projects.compactMap(\.teamID) + data.clients.compactMap(\.teamID)) {
            merged = Self.merge(Self.teamSlice(data, team: team), into: merged)
        }
        data = merged
        lastError = nil
        loadFailed = false
        saveNow()
    }

    // MARK: Personal and team records

    /// What data.json and the personal sync folder hold: everything except team records.
    /// Focus intervals always stay personal.
    static func personal(_ d: AppData) -> AppData {
        var p = d
        let teamProjects = Set(d.projects.filter { $0.teamID != nil }.map(\.id))
        let teamTasks = Set(d.tasks.filter { teamProjects.contains($0.projectID) }.map(\.id))
        p.clients.removeAll { $0.teamID != nil }
        p.projects.removeAll { $0.teamID != nil }
        p.tasks.removeAll { teamProjects.contains($0.projectID) }
        p.entries.removeAll { teamTasks.contains($0.taskID) }
        return p
    }

    /// One team's records: its clients and projects, their tasks, and this person's entries on them.
    static func teamSlice(_ d: AppData, team: UUID) -> AppData {
        var t = AppData()
        t.clients = d.clients.filter { $0.teamID == team }
        t.projects = d.projects.filter { $0.teamID == team }
        let pids = Set(t.projects.map(\.id))
        t.tasks = d.tasks.filter { pids.contains($0.projectID) }
        let tids = Set(t.tasks.map(\.id))
        t.entries = d.entries.filter { tids.contains($0.taskID) }
        return t
    }

    /// Adds records whose ids are not there yet.
    static func merge(_ slice: AppData, into d: AppData) -> AppData {
        var out = d
        func add<T: Identifiable>(_ items: [T], _ list: inout [T]) where T.ID == UUID {
            let have = Set(list.map(\.id))
            list += items.filter { !have.contains($0.id) }
        }
        add(slice.clients, &out.clients)
        add(slice.projects, &out.projects)
        add(slice.tasks, &out.tasks)
        add(slice.entries, &out.entries)
        return out
    }

    /// Ids of every team record in the data (the personal sync must never touch them).
    var teamRecordIDs: Set<String> {
        let t = Self.teamSlices(data)
        return Set((t.clients.map(\.id) + t.projects.map(\.id) + t.tasks.map(\.id) + t.entries.map(\.id)).map { $0.uuidString.lowercased() })
    }

    static func teamSlices(_ d: AppData) -> AppData {
        var t = AppData()
        t.clients = d.clients.filter { $0.teamID != nil }
        t.projects = d.projects.filter { $0.teamID != nil }
        let pids = Set(t.projects.map(\.id))
        t.tasks = d.tasks.filter { pids.contains($0.projectID) }
        let tids = Set(t.tasks.map(\.id))
        t.entries = d.entries.filter { tids.contains($0.taskID) }
        return t
    }

    func isTeamProject(_ id: UUID?) -> Bool { project(id)?.teamID != nil }
    func teamID(forTask taskID: UUID) -> UUID? { project(task(taskID)?.projectID)?.teamID }

    // MARK: Lookups

    func client(_ id: UUID?) -> Client? { id.flatMap { clientByID[$0] } }
    func project(_ id: UUID?) -> Project? { id.flatMap { projectByID[$0] } }
    func task(_ id: UUID?) -> TaskItem? { id.flatMap { taskByID[$0] } }
    func entry(_ id: UUID) -> TimeEntry? { data.entries.first { $0.id == id } }

    func tasks(for projectID: UUID) -> [TaskItem] {
        data.tasks.filter { $0.projectID == projectID }.sorted { $0.createdAt < $1.createdAt }
    }

    var activeProjects: [Project] {
        data.projects.filter { !$0.archived }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var sortedClients: [Client] {
        data.clients.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var allProjectsSorted: [Project] {
        data.projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func projectName(forTask taskID: UUID) -> String {
        project(task(taskID)?.projectID)?.name ?? "—"
    }

    func clientName(forTask taskID: UUID) -> String {
        client(project(task(taskID)?.projectID)?.clientID)?.name ?? ""
    }

    func color(forTask taskID: UUID) -> Color {
        Color(hex: project(task(taskID)?.projectID)?.colorHex ?? "#888888")
    }

    struct TaskChoice: Identifiable {
        let id: UUID
        let label: String
    }

    /// Tasks you can log time to, labelled "Client › Project › Task".
    func taskChoices(including extra: UUID? = nil) -> [TaskChoice] {
        var result: [TaskChoice] = []
        for p in allProjectsSorted {
            let prefix = [client(p.clientID)?.name, p.name].compactMap { $0 }.joined(separator: " › ")
            for t in tasks(for: p.id) where (!p.archived && !t.completed) || t.id == extra {
                result.append(TaskChoice(id: t.id, label: "\(prefix) › \(t.name)"))
            }
        }
        return result
    }

    // MARK: Money & time

    func rate(for task: TaskItem) -> Double {
        task.hourlyRate ?? project(task.projectID)?.defaultHourlyRate ?? 0
    }

    func rounding(for task: TaskItem) -> (minutes: Int, method: RoundingMethod) {
        if let m = task.roundingMethod {
            return (task.roundingMinutes ?? 0, m)
        }
        let p = project(task.projectID)
        return (p?.defaultRoundingMinutes ?? 0, p?.defaultRoundingMethod ?? .none)
    }

    /// Duration after the task's rounding rule. Running timers are not rounded.
    func duration(_ e: TimeEntry, now: Date = Date()) -> TimeInterval {
        if let seconds = e.reportSeconds { return seconds }
        let raw = e.rawDuration(now: now)
        guard !e.isRunning, let t = task(e.taskID) else { return raw }
        let r = rounding(for: t)
        return Rounding.apply(raw, minutes: r.minutes, method: r.method)
    }

    func isBillable(_ e: TimeEntry) -> Bool { task(e.taskID)?.billable ?? false }

    func amount(_ e: TimeEntry, now: Date = Date()) -> Double {
        guard let t = task(e.taskID), t.billable else { return 0 }
        // On a team project, a role with its own hourly rate wins (as in the team's reports).
        let roleRate = e.roleID == nil ? nil : TeamManager.roleRate(e, team: teamID(forTask: t.id))
        return duration(e, now: now) / 3600 * (roleRate ?? rate(for: t))
    }

    func totalDuration(taskID: UUID) -> TimeInterval {
        data.entries.reduce(0) { $1.taskID == taskID ? $0 + duration($1) : $0 }
    }

    func totals(projectID: UUID) -> (duration: TimeInterval, amount: Double) {
        let ids = Set(data.tasks.filter { $0.projectID == projectID }.map(\.id))
        var d: TimeInterval = 0
        var a: Double = 0
        for e in data.entries where ids.contains(e.taskID) {
            d += duration(e)
            a += amount(e)
        }
        return (d, a)
    }

    func todayTotal(now: Date = Date()) -> TimeInterval {
        let dayStart = Calendar.current.startOfDay(for: now)
        var total: TimeInterval = 0
        for e in data.entries {
            let end = e.end ?? now
            guard end > dayStart else { continue }
            total += max(0, min(end, now).timeIntervalSince(max(e.start, dayStart)))
        }
        return total
    }

    func entries(in interval: DateInterval?) -> [TimeEntry] {
        guard let interval else { return data.entries }
        return data.entries.filter { $0.start >= interval.start && $0.start < interval.end }
    }

    func fmt(_ t: TimeInterval, seconds: Bool = false) -> String {
        Formatting.duration(t, format: data.settings.timeFormat, seconds: seconds)
    }

    func money(_ v: Double) -> String {
        Formatting.money(v, currency: data.settings.currencyCode)
    }

    // MARK: Timers

    var runningEntries: [TimeEntry] {
        data.entries.filter(\.isRunning).sorted { $0.start < $1.start }
    }

    func runningEntry(for taskID: UUID) -> TimeEntry? {
        data.entries.first { $0.taskID == taskID && $0.isRunning }
    }

    func start(taskID: UUID, at date: Date = Date()) {
        guard !loadFailed, task(taskID) != nil, runningEntry(for: taskID) == nil else { return }
        if !data.settings.allowSimultaneousTimers {
            stopAll(at: date)
        }
        var entry = TimeEntry(taskID: taskID, start: date, end: nil)
        if let team = teamID(forTask: taskID), let space = TeamManager.shared.space(team), let me = space.me,
           let p = task(taskID)?.projectID {
            entry.memberID = me
            entry.roleID = space.state?.assigns[TeamAssign.key(p, me)]?.roleID
        }
        data.entries.append(entry)
        data.lastTaskID = taskID
    }

    func stop(entryID: UUID, at date: Date = Date(), prompt: Bool = true) {
        guard let i = data.entries.firstIndex(where: { $0.id == entryID }), data.entries[i].isRunning else { return }
        let end = max(date, data.entries[i].start)
        let minimum = TimeInterval(data.settings.ignoreShorterThanSeconds)
        if minimum > 0 && end.timeIntervalSince(data.entries[i].start) < minimum {
            data.entries.remove(at: i)
        } else {
            data.entries[i].end = end
            if prompt { onEntryFinished?(entryID) }
        }
    }

    func stopAll(at date: Date = Date(), prompt: Bool = true) {
        for e in runningEntries { stop(entryID: e.id, at: date, prompt: prompt) }
    }

    func toggle(taskID: UUID) {
        if let r = runningEntry(for: taskID) {
            stop(entryID: r.id)
        } else {
            start(taskID: taskID)
        }
    }

    /// Global hotkey action: stop whatever runs, or restart the last task.
    func toggleLast() {
        if !runningEntries.isEmpty {
            stopAll()
        } else if let last = data.lastTaskID ?? data.entries.max(by: { $0.start < $1.start })?.taskID {
            start(taskID: last)
        }
    }

    func moveStart(entryID: UUID, by seconds: TimeInterval) {
        updateEntry(entryID) { e in
            let newStart = e.start.addingTimeInterval(seconds)
            e.start = min(newStart, e.end ?? Date())
        }
    }

    func recentTasks(limit: Int = 6) -> [TaskItem] {
        var seen = Set<UUID>()
        var result: [TaskItem] = []
        for e in data.entries.sorted(by: { $0.start > $1.start }) {
            guard !seen.contains(e.taskID), let t = task(e.taskID), !t.completed,
                  let p = project(t.projectID), !p.archived else { continue }
            seen.insert(e.taskID)
            result.append(t)
            if result.count == limit { break }
        }
        return result
    }

    func applyHotkeySetting() {
        if !loadFailed && data.settings.hotkeyEnabled {
            HotKeyManager.shared.register()
        } else {
            HotKeyManager.shared.unregister()
        }
    }

    // MARK: Editing

    func upsert(_ c: Client) {
        if let i = data.clients.firstIndex(where: { $0.id == c.id }) { data.clients[i] = c } else { data.clients.append(c) }
    }

    func upsert(_ p: Project) {
        if let i = data.projects.firstIndex(where: { $0.id == p.id }) { data.projects[i] = p } else { data.projects.append(p) }
    }

    func upsert(_ t: TaskItem) {
        if let i = data.tasks.firstIndex(where: { $0.id == t.id }) { data.tasks[i] = t } else { data.tasks.append(t) }
    }

    func upsert(_ e: TimeEntry) {
        if let i = data.entries.firstIndex(where: { $0.id == e.id }) { data.entries[i] = e } else { data.entries.append(e) }
    }

    func updateEntry(_ id: UUID, _ change: (inout TimeEntry) -> Void) {
        guard let i = data.entries.firstIndex(where: { $0.id == id }) else { return }
        change(&data.entries[i])
    }

    func updateEntries(_ ids: Set<UUID>, _ change: (inout TimeEntry) -> Void) {
        var copy = data.entries
        for i in copy.indices where ids.contains(copy[i].id) { change(&copy[i]) }
        data.entries = copy
    }

    func deleteClient(_ id: UUID) {
        var d = data
        d.clients.removeAll { $0.id == id }
        for i in d.projects.indices where d.projects[i].clientID == id { d.projects[i].clientID = nil }
        data = d
    }

    func deleteProject(_ id: UUID) {
        var d = data
        let taskIDs = Set(d.tasks.filter { $0.projectID == id }.map(\.id))
        d.entries.removeAll { taskIDs.contains($0.taskID) }
        d.focusIntervals.removeAll { $0.taskID.map(taskIDs.contains) ?? false }
        d.tasks.removeAll { $0.projectID == id }
        d.projects.removeAll { $0.id == id }
        data = d
    }

    func deleteTask(_ id: UUID) {
        var d = data
        d.entries.removeAll { $0.taskID == id }
        d.focusIntervals.removeAll { $0.taskID == id }
        d.tasks.removeAll { $0.id == id }
        data = d
    }

    /// Deletes time entries and the focus intervals they were recorded in.
    func deleteEntries(_ ids: Set<UUID>) {
        var d = data
        let removed = d.entries.filter { ids.contains($0.id) }
        d.entries.removeAll { ids.contains($0.id) }
        d.focusIntervals.removeAll { interval in
            guard interval.phase == .work else { return false }
            if interval.entryIDs.contains(where: { ids.contains($0) }) { return true }
            // Intervals saved before v0.5 have no entry links: match by task and overlapping time.
            guard interval.entryIDs.isEmpty else { return false }
            return removed.contains { e in
                e.taskID == interval.taskID && e.start < interval.end.addingTimeInterval(1)
                    && (e.end ?? Date()) > interval.start.addingTimeInterval(-1)
            }
        }
        data = d
    }

    func setArchived(_ projectID: UUID, _ archived: Bool) {
        guard let i = data.projects.firstIndex(where: { $0.id == projectID }) else { return }
        if archived {
            // Stop timers on the project being archived.
            let taskIDs = Set(tasks(for: projectID).map(\.id))
            for e in runningEntries where taskIDs.contains(e.taskID) { stop(entryID: e.id) }
        }
        data.projects[i].archived = archived
    }

    /// Removes focus work intervals whose time entries were deleted.
    func pruneOrphanFocusIntervals() {
        let entryIDs = Set(data.entries.map(\.id))
        let kept = data.focusIntervals.filter { i in
            guard i.phase == .work, let task = i.taskID else { return true }
            if !i.entryIDs.isEmpty { return i.entryIDs.contains(where: entryIDs.contains) }
            return data.entries.contains { e in
                e.taskID == task && e.start < i.end.addingTimeInterval(1) && (e.end ?? Date()) > i.start.addingTimeInterval(-1)
            }
        }
        if kept.count != data.focusIntervals.count { data.focusIntervals = kept }
    }

    // MARK: Focus stats

    func completedFocusCount(on day: Date = Date(), taskID: UUID? = nil) -> Int {
        let cal = Calendar.current
        return data.focusIntervals.filter {
            $0.phase == .work && $0.completed && cal.isDate($0.start, inSameDayAs: day) && (taskID == nil || $0.taskID == taskID)
        }.count
    }

    func completedFocusCount(taskID: UUID) -> Int {
        data.focusIntervals.filter { $0.phase == .work && $0.completed && $0.taskID == taskID }.count
    }

    func entryCount(projectID: UUID) -> Int {
        let ids = Set(tasks(for: projectID).map(\.id))
        return data.entries.filter { ids.contains($0.taskID) }.count
    }
}
