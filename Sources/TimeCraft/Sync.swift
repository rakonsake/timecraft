import Foundation
import AppKit
import CryptoKit
import IOKit

enum AppPaths {
    /// ~/Library/Application Support/TimeCraft, or $TIMECRAFT_SUPPORT_DIR when set (used for testing).
    static let supportFolder: URL = {
        if let custom = ProcessInfo.processInfo.environment["TIMECRAFT_SUPPORT_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("TimeCraft", isDirectory: true)
    }()
}

/// Syncs TimeCraft data through a folder in any cloud drive (iCloud Drive, Dropbox, OneDrive, Google Drive).
///
/// Each device appends its own changes to its own file, `<deviceID>.jsonl`, in the sync folder and
/// only ever writes that file, so the cloud drive never sees two devices editing the same file.
/// Every device reads all the other files and keeps the newest change per record
/// (newest time wins; ties go to the higher device id). Deletions are kept as markers so an older
/// copy elsewhere cannot bring a record back. See SYNC_FORMAT.md for the file format.
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    static let folderName = "TimeCraft Sync"
    static let formatVersion = 1

    struct Stamp: Codable, Equatable {
        var t: Double        // seconds since 1970
        var d: String        // device id
        var h: String?       // hash of the record's JSON; nil when deleted
        var del: Bool

        func isNewer(than o: Stamp) -> Bool { t != o.t ? t > o.t : d > o.d }
    }

    struct DeviceInfo: Codable, Equatable {
        var name: String
        var lastChange: Date?
    }

    struct State: Codable {
        var shareDiary: Bool?
        var folderPath: String?
        var deviceID = UUID().uuidString.lowercased()
        var hardwareID = ""
        var stamps: [String: Stamp] = [:]
        /// Bytes already read from each other device's file.
        var offsets: [String: UInt64] = [:]
        var devices: [String: DeviceInfo] = [:]
        var lastSync: Date?
        /// The folder these stamps belong to. Kept after Disconnect, so reconnecting to the same
        /// folder only sends what changed here in the meantime.
        var knownFolder: String?
        /// Set by Connect: the next sync reads the folder before sending anything.
        var joinPending: Bool?
    }

    @Published private(set) var folderURL: URL?
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var devices: [String: DeviceInfo] = [:]
    @Published private(set) var isSyncing = false
    /// Set when a push was held back because it would delete a large share of records.
    @Published private(set) var heldDeletions: (count: Int, of: Int)?
    private var allowMassDeleteOnce = false

    /// The person confirmed the big deletion is intended (e.g. a deleted project or a restored backup).
    func pushHeldDeletionsAnyway() {
        allowMassDeleteOnce = true
        heldDeletions = nil
        syncNow()
    }

    @Published private(set) var shareDiary = false
    /// After connecting: records changed both here and on another device while apart. The other
    /// device's version was kept; this Mac's is in the backup made when connecting.
    @Published private(set) var joinConflicts = 0

    func setDiarySharing(_ value: Bool) {
        guard value != shareDiary else { return }
        state.shareDiary = value
        shareDiary = value
        if !value {
            // Changing privacy alone must never publish a blank replacement.
            for e in Store.shared.data.entries {
                let key = "entry:" + e.id.uuidString.lowercased()
                if let full = try? Self.recordEncoder.encode(e), state.stamps[key]?.h == Self.hash(full),
                   let redacted = Self.entryJSON(e, share: false) {
                    state.stamps[key]?.h = Self.hash(redacted)
                }
            }
        }
        saveState()
    }

    private var state: State
    private let stateURL: URL
    private var pollTimer: Timer?

    var deviceID: String { state.deviceID }
    var isEnabled: Bool { folderURL != nil }

    private static let recordEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private init() {
        let folder = AppPaths.supportFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        stateURL = folder.appendingPathComponent("sync-state.json")
        var s = (try? Data(contentsOf: stateURL)).flatMap { try? Store.decoder.decode(State.self, from: $0) } ?? State()
        // A copied or migrated Mac keeps this file: give it a new identity so two Macs never share one change file.
        let hw = SyncEngine.hardwareUUID()
        if s.hardwareID != hw {
            s.deviceID = UUID().uuidString.lowercased()
            s.hardwareID = hw
            s.offsets = [:]
        }
        if s.knownFolder == nil { s.knownFolder = s.folderPath }
        state = s
        shareDiary = s.shareDiary ?? (s.folderPath != nil)
        folderURL = s.folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
        lastSync = s.lastSync
        devices = s.devices
    }

    // MARK: Lifecycle

    /// Called once at launch: hooks into saving, syncs, then checks for changes every 15 seconds and on activation.
    func start() {
        Store.shared.onSaved = { [weak self] in
            self?.pushLocalChanges()
            TeamManager.shared.localChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.syncNow()
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.syncNow() }
        pollTimer?.tolerance = 3
        syncNow()
    }

    /// Starts syncing with a folder the user picked. Returns the folder actually used.
    @discardableResult
    func connect(to picked: URL) -> URL {
        let target = SyncEngine.syncFolder(for: picked)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            lastError = "Could not use that folder: \(error.localizedDescription)"
            return target
        }
        guard Store.shared.backupNow() else { lastError = "Backup failed. Sync was not connected."; return target }
        state.shareDiary = shareDiary
        if state.knownFolder != target.path {
            // A different folder: forget what this device knew about any earlier one.
            state.stamps = [:]
            state.devices = [:]
            state.lastSync = nil
            devices = [:]
            lastSync = nil
        }
        // Same folder again: keep the stamps, so only records changed here while disconnected are sent.
        state.folderPath = target.path
        state.knownFolder = target.path
        state.offsets = [:]          // read every device's file again (re-applying is harmless)
        state.joinPending = true     // read before sending, so old data here never overrides newer data there
        joinConflicts = 0
        folderURL = target
        saveState()
        syncNow()
        return target
    }

    func disconnect() {
        state.folderPath = nil
        state.offsets = [:]
        folderURL = nil
        saveState()
    }

    /// If the user picked the sync folder itself (or a folder that already holds change files), use it as is;
    /// otherwise use a "TimeCraft Sync" folder inside it.
    static func syncFolder(for picked: URL) -> URL {
        if picked.lastPathComponent == folderName { return picked }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: picked.path)) ?? []
        if files.contains(where: { $0.hasSuffix(".jsonl") }) { return picked }
        return picked.appendingPathComponent(folderName, isDirectory: true)
    }

    // MARK: Sync

    func syncNow() {
        guard isEnabled, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        lastError = nil
        if state.joinPending == true {
            // Joining: take in the folder first, then send only what is new or changed here.
            guard !Store.shared.loadFailed else {
                lastError = "Sync paused: your data file could not be read. Restore a backup in Settings › Data, then sync resumes."
                return
            }
            joinConflicts = pullRemoteChanges(joining: true)
            guard lastError == nil else { return }
            state.joinPending = nil
            saveState()
            pushLocalChanges()
            if lastError == nil {
                state.lastSync = Date()
                lastSync = state.lastSync
                saveState()
            }
            return
        }
        pushLocalChanges()
        guard !Store.shared.loadFailed, lastError == nil else { return }
        pullRemoteChanges()
        if lastError == nil {
            state.lastSync = Date()
            lastSync = state.lastSync
            saveState()
        }
    }

    /// Writes every record that changed since it was last written (or was never written) to this device's file.
    func pushLocalChanges() {
        guard let folder = folderURL else { return }
        guard !Store.shared.loadFailed else {
            lastError = "Sync paused: your data file could not be read. Restore a backup in Settings › Data, then sync resumes."
            return
        }
        let data = Store.shared.data
        let now = Date().timeIntervalSince1970
        var lines: [String] = []
        var newStamps: [String: Stamp] = [:]
        var present = Set<String>()

        for r in SyncEngine.records(of: data, share: shareDiary) {
            present.insert(r.key)
            let h = SyncEngine.hash(r.json)
            let old = state.stamps[r.key]
            guard old?.h != h || old?.del == true else { continue }
            let stamp = Stamp(t: max(now, (old?.t ?? 0) + 0.001), d: state.deviceID, h: h, del: false)
            newStamps[r.key] = stamp
            lines.append(SyncEngine.line(kind: r.kind, id: r.id, stamp: stamp, json: r.json))
        }
        for (key, old) in state.stamps where !old.del && !present.contains(key) {
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let stamp = Stamp(t: max(now, old.t + 0.001), d: state.deviceID, h: nil, del: true)
            newStamps[key] = stamp
            lines.append(SyncEngine.line(kind: parts[0], id: parts[1], stamp: stamp, json: nil))
        }
        guard !lines.isEmpty else { return }

        // Safety net: refuse to send out a wipe. Deleting more than half of everything
        // (and more than 20 records) in one go is almost certainly a data problem, not the user.
        let deletions = newStamps.values.filter(\.del).count
        let known = state.stamps.values.filter { !$0.del }.count
        if deletions > 20 && deletions * 2 > known && !allowMassDeleteOnce {
            // Stamps are not updated, so the same deletions are offered again on the next sync.
            heldDeletions = (deletions, known)
            lastError = "Sync paused: this Mac would delete \(deletions) of \(known) records on your other devices."
            return
        }
        allowMassDeleteOnce = false
        heldDeletions = nil

        let file = folder.appendingPathComponent("\(state.deviceID).jsonl")
        do {
            try append(lines: lines, to: file)
        } catch {
            lastError = "Could not write to the sync folder: \(error.localizedDescription)"
            return
        }
        for (k, v) in newStamps { state.stamps[k] = v }
        lastError = nil
        saveState()
    }

    /// Reads what other devices wrote since last time and applies every change newer than ours.
    /// When joining, returns how many records had unsent changes here that a newer change replaced.
    @discardableResult
    func pullRemoteChanges(joining: Bool = false) -> Int {
        guard let folder = folderURL else { return 0 }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            lastError = "Could not read the sync folder: \(error.localizedDescription)"
            return 0
        }
        let previous = state
        var data = Store.shared.data
        var changed = false
        var devs = state.devices
        // Records changed here but not sent yet (only possible while joining).
        var unsent = Set<String>()
        if joining {
            for r in SyncEngine.records(of: data, share: shareDiary) where state.stamps[r.key]?.h != SyncEngine.hash(r.json) {
                unsent.insert(r.key)
            }
        }
        var overridden = Set<String>()
        let teamIDs = Store.shared.teamRecordIDs

        for name in names where name.hasSuffix(".jsonl") && name != "\(state.deviceID).jsonl" {
            let device = String(name.dropLast(6))
            let url = folder.appendingPathComponent(name)
            var offset = state.offsets[name] ?? 0
            guard let chunk = readNewBytes(url, from: &offset) else { continue }
            for raw in chunk.split(separator: UInt8(ascii: "\n")) {
                guard let obj = (try? JSONSerialization.jsonObject(with: Data(raw))) as? [String: Any] else { continue }
                if obj["hdr"] != nil {
                    devs[device, default: DeviceInfo(name: device)].name = obj["n"] as? String ?? device
                    continue
                }
                guard let kind = obj["k"] as? String, let id = obj["id"] as? String,
                      let t = obj["t"] as? Double, let d = obj["d"] as? String else { continue }
                let del = obj["del"] as? Bool ?? false
                var info = devs[device, default: DeviceInfo(name: device)]
                info.lastChange = max(info.lastChange ?? .distantPast, Date(timeIntervalSince1970: t))
                devs[device] = info

                let key = "\(kind):\(id)"
                // A record that now belongs to a team (shared from this person's other Mac, or edited
                // by an older TimeCraft) is managed by the team folder, never by the personal one.
                if teamIDs.contains(id.lowercased()) { continue }
                var incoming = Stamp(t: t, d: d, h: nil, del: del)
                if let cur = state.stamps[key], !incoming.isNewer(than: cur) { continue }
                if del {
                    if SyncEngine.remove(kind: kind, id: id, from: &data) {
                        changed = true
                        if unsent.contains(key) { overridden.insert(key) }
                    }
                } else {
                    let before = unsent.contains(key) ? SyncEngine.records(of: data, share: shareDiary).first { $0.key == key }.map { SyncEngine.hash($0.json) } : nil
                    guard let rec = obj["rec"] as? [String: Any],
                          let recID = rec["id"] as? String, recID.lowercased() == id.lowercased(),
                          let recData = try? JSONSerialization.data(withJSONObject: rec),
                          let json = SyncEngine.put(kind: kind, json: recData, into: &data, share: shareDiary) else { continue }
                    incoming.h = SyncEngine.hash(json)
                    changed = true
                    if let before, before != incoming.h { overridden.insert(key) }
                }
                state.stamps[key] = incoming
            }
            state.offsets[name] = offset
        }
        state.devices = devs
        devices = devs
        if changed {
            do {
                let raw = try Store.encoder.encode(Store.personal(data))
                _ = try Store.checkedData(raw)
                try raw.write(to: Store.shared.fileURL, options: .atomic)
                Store.shared.data = data
            } catch {
                state = previous
                devices = previous.devices
                lastError = "Cannot apply remote changes: " + error.localizedDescription
                return 0
            }
        }
        saveState()
        return overridden.count
    }

    // MARK: Records

    private struct Record {
        let kind: String
        let id: String
        let json: Data
        var key: String { "\(kind):\(id)" }
    }

    /// The synced collections. Settings and the last-used task stay per device.
    private static func records(of all: AppData, share: Bool) -> [Record] {
        // Team records sync through their team folder only.
        let d = Store.personal(all)
        let teamTasks = Set(Store.teamSlices(all).tasks.map(\.id))
        var out: [Record] = []
        func add<T: Encodable & Identifiable>(_ kind: String, _ items: [T]) where T.ID == UUID {
            for item in items {
                if let json = try? recordEncoder.encode(item) {
                    out.append(Record(kind: kind, id: item.id.uuidString.lowercased(), json: json))
                }
            }
        }
        add("client", d.clients)
        add("project", d.projects)
        add("task", d.tasks)
        for entry in d.entries {
            if let json = entryJSON(entry, share: share) {
                out.append(Record(kind: "entry", id: entry.id.uuidString.lowercased(), json: json))
            }
        }
        add("focus", d.focusIntervals.filter { $0.taskID.map { !teamTasks.contains($0) } ?? true })
        return out
    }

    static func entryJSON(_ entry: TimeEntry, share: Bool) -> Data? {
        guard let raw = try? recordEncoder.encode(entry) else { return nil }
        if share { return raw }
        guard var fields = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return nil }
        fields.removeValue(forKey: "diary")
        fields.removeValue(forKey: "rating")
        return try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Inserts or replaces a record. Returns the record re-encoded the way this app encodes it, or nil if unreadable.
    static func put(kind: String, json: Data, into d: inout AppData, share: Bool) -> Data? {
        func upsert<T: Codable & Identifiable>(_ type: T.Type, _ list: inout [T]) -> Data? {
            guard let item = try? Store.decoder.decode(T.self, from: json) else { return nil }
            if let i = list.firstIndex(where: { $0.id == item.id }) { list[i] = item } else { list.append(item) }
            return try? recordEncoder.encode(item)
        }
        switch kind {
        case "client": return upsert(Client.self, &d.clients)
        case "project": return upsert(Project.self, &d.projects)
        case "task": return upsert(TaskItem.self, &d.tasks)
        case "entry":
            guard var entry = try? Store.decoder.decode(TimeEntry.self, from: json),
                  let fields = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
            let index = d.entries.firstIndex { $0.id == entry.id }
            if !share || fields["diary"] == nil {
                entry.diary = index.map { d.entries[$0].diary } ?? ""
                entry.rating = index.flatMap { d.entries[$0].rating }
            }
            if let index { d.entries[index] = entry } else { d.entries.append(entry) }
            return entryJSON(entry, share: share)
        case "focus": return upsert(FocusInterval.self, &d.focusIntervals)
        default: return nil
        }
    }

    private static func remove(kind: String, id: String, from d: inout AppData) -> Bool {
        guard let uuid = UUID(uuidString: id) else { return false }
        func drop<T: Identifiable>(_ list: inout [T]) -> Bool where T.ID == UUID {
            let n = list.count
            list.removeAll { $0.id == uuid }
            return list.count != n
        }
        switch kind {
        case "client": return drop(&d.clients)
        case "project": return drop(&d.projects)
        case "task": return drop(&d.tasks)
        case "entry": return drop(&d.entries)
        case "focus": return drop(&d.focusIntervals)
        default: return false
        }
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func line(kind: String, id: String, stamp: Stamp, json: Data?) -> String {
        var s = "{\"d\":\"\(stamp.d)\",\"id\":\"\(id)\",\"k\":\"\(kind)\",\"t\":\(String(format: "%.3f", stamp.t))"
        if let json, let rec = String(data: json, encoding: .utf8) {
            s += ",\"rec\":\(rec)"
        } else {
            s += ",\"del\":true"
        }
        return s + "}"
    }

    // MARK: Files

    private func append(lines: [String], to url: URL) throws {
        var body = lines.joined(separator: "\n") + "\n"
        var coordError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordError) { u in
            do {
                if !FileManager.default.fileExists(atPath: u.path) {
                    let name = Host.current().localizedName ?? "Mac"
                    let header: [String: Any] = ["hdr": SyncEngine.formatVersion, "d": state.deviceID, "n": name, "app": "TimeCraft"]
                    if let h = try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]),
                       let hs = String(data: h, encoding: .utf8) {
                        body = hs + "\n" + body
                    }
                    try Data(body.utf8).write(to: u, options: .atomic)
                } else {
                    let fh = try FileHandle(forWritingTo: u)
                    defer { try? fh.close() }
                    try fh.seekToEnd()
                    try fh.write(contentsOf: Data(body.utf8))
                }
            } catch {
                writeError = error
            }
        }
        if let e = coordError ?? writeError { throw e }
    }

    /// Returns complete lines added since `offset` and moves `offset` past them.
    /// Reading a file that the cloud drive has not downloaded yet makes macOS download it.
    private func readNewBytes(_ url: URL, from offset: inout UInt64) -> Data? {
        var result: Data?
        var newOffset = offset
        var coordError: NSError?
        let start = offset
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            guard let fh = try? FileHandle(forReadingFrom: u) else { return }
            defer { try? fh.close() }
            let size = (try? fh.seekToEnd()) ?? 0
            var from = start
            if size < from { from = 0 }   // the file was replaced: read it again (re-applying is harmless)
            guard size > from else { return }
            try? fh.seek(toOffset: from)
            guard let bytes = try? fh.readToEnd(), let lastNewline = bytes.lastIndex(of: UInt8(ascii: "\n")) else { return }
            let complete = bytes[bytes.startIndex...lastNewline]
            result = Data(complete)
            newOffset = from + UInt64(complete.count)
        }
        offset = newOffset
        return result
    }

    private func saveState() {
        do {
            let e = JSONEncoder()
            e.dateEncodingStrategy = .iso8601
            try e.encode(state).write(to: stateURL, options: .atomic)
        } catch {
            lastError = "Could not save sync state: \(error.localizedDescription)"
        }
    }

    static func hardwareUUID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? String) ?? ""
    }
}
