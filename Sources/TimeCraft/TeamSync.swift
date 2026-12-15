import Foundation
import AppKit
import CryptoKit

/// A join request in `join/<deviceID>.json`, signed by the requesting device's own key.
struct TeamJoinRequest: Identifiable, Hashable {
    var id: String { device }
    var device: String
    var name: String
    var deviceName: String
    var key: String
    var member: UUID?       // set when the person is already a member and adds another device
    var proof: String?
    var t: Double

    var code: String { TeamCrypto.shortCode(key) }

    static func parse(_ data: Data, team: UUID) -> TeamJoinRequest? {
        let first = data.split(separator: UInt8(ascii: "\n")).first.map { Data($0) } ?? data
        guard let env = TeamCrypto.open(first), (env.fields["join"] as? Int) == 1,
              (env.fields["team"] as? String)?.lowercased() == team.uuidString.lowercased(),
              let d = (env.fields["d"] as? String)?.lowercased(), let key = env.fields["key"] as? String,
              TeamCrypto.verify(env.payload, signature: env.sig, key: key) else { return nil }
        return TeamJoinRequest(device: d, name: env.fields["name"] as? String ?? "?",
                               deviceName: env.fields["deviceName"] as? String ?? "",
                               key: key, member: (env.fields["member"] as? String).flatMap(UUID.init(uuidString:)),
                               proof: env.fields["proof"] as? String, t: (env.fields["t"] as? NSNumber)?.doubleValue ?? 0)
    }
}

/// One team this Mac belongs to (or asked to join): its folder, keys, and the folded state.
final class TeamSpace: ObservableObject, Identifiable {
    static let folderName = "TimeCraft Team"

    struct Local: Codable {
        var teamID: UUID
        var folderPath: String
        var deviceID: String
        var hardwareID: String
        var deviceName: String
        var myName: String
        var claimedMember: UUID?
        var offsets: [String: UInt64] = [:]
        var tails: [String: String] = [:]
        var headerKeys: [String: String] = [:]
        var tampered: [String: String] = [:]
        var badLines: [String: Int] = [:]
        /// Hash of each team record as last applied to this Mac's data, by "kind:id".
        var base: [String: String] = [:]
        var lastT: Double = 0
        var lastSync: Date?
        /// Shared work already turned into this person's own entry here (optional: older files lack it).
        var sharedDone: [String]?
    }

    let id: UUID
    let dir: URL
    @Published private(set) var local: Local
    @Published private(set) var state: TeamState?
    @Published private(set) var me: UUID?
    @Published private(set) var requests: [TeamJoinRequest] = []
    @Published var lastError: String?
    @Published private(set) var lastSync: Date?
    @Published private(set) var heldDeletions: Int?
    /// Shared work someone else logged for this person, added at the last syncs (shown on the dashboard).
    @Published var sharedAdded: [TeamSharedWork] = []
    /// The last sync could not write this Mac's changes to the team folder.
    private(set) var lastPushFailed = false
    private var allowMassDeleteOnce = false
    private var key: P256.Signing.PrivateKey
    private var lines: [TeamLine] = []
    private var genesis: TeamGenesis?
    private var syncing = false
    /// Set while leaving: this space must never sync again.
    var detached = false

    /// This Mac's copy of the team's records (mine.json) was unreadable, or is gone although this
    /// Mac had synced records before. Until it is rebuilt from the team folder, nothing this Mac
    /// holds for the team is trusted: no changes and no deletions are sent.
    var needsRecovery: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent(Self.recoverMarker).path)
            || (!local.base.isEmpty && !fm.fileExists(atPath: dir.appendingPathComponent("mine.json").path))
    }
    static let recoverMarker = "recover"

    var name: String { state?.settings.name ?? genesis?.name ?? "Team" }
    var folderURL: URL { URL(fileURLWithPath: local.folderPath, isDirectory: true) }
    var myKey: String { TeamCrypto.publicKeyString(key) }
    var myCode: String { TeamCrypto.shortCode(myKey) }
    var myLevel: TeamLevel? { state?.level(me) }
    var isAdmin: Bool { state?.isAdmin(me) ?? false }
    var isPending: Bool { me == nil && state?.devices[local.deviceID]?.revokedAt == nil }
    var wasRefused: Bool { state?.devices[local.deviceID]?.revokedAt != nil }

    static var root: URL { AppPaths.supportFolder.appendingPathComponent("teams", isDirectory: true) }

    // MARK: Loading

    init?(dir: URL) {
        guard let raw = try? Data(contentsOf: dir.appendingPathComponent("space.json")),
              var l = try? Store.decoder.decode(Local.self, from: raw),
              let keyData = try? Data(contentsOf: dir.appendingPathComponent("device.key")),
              let k = try? P256.Signing.PrivateKey(rawRepresentation: keyData) else { return nil }
        let hw = SyncEngine.hardwareUUID()
        if l.hardwareID != hw && !l.hardwareID.isEmpty {
            // A copied Mac must not write into another Mac's log: it has to join again.
            return nil
        }
        l.hardwareID = hw
        id = l.teamID
        self.dir = dir
        local = l
        key = k
        genesis = (try? Data(contentsOf: dir.appendingPathComponent("team.json"))).flatMap(TeamGenesis.parse)
        loadMirror()
        refold()
    }

    private func loadMirror() {
        lines = []
        let mirror = dir.appendingPathComponent("mirror", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: mirror.path)) ?? []
        for name in files.sorted() where name.hasSuffix(".jsonl") {
            let device = String(name.dropLast(6))
            guard let key = local.headerKeys[name], let data = try? Data(contentsOf: mirror.appendingPathComponent(name)) else { continue }
            var seq = 0
            for raw in data.split(separator: UInt8(ascii: "\n")) {
                seq += 1
                guard let env = TeamCrypto.open(Data(raw)), let l = TeamLine(fields: env.fields, device: device, key: key, seq: seq) else { continue }
                lines.append(l)
            }
        }
    }

    private func refold() {
        guard let genesis else { return }
        let s = TeamFold.fold(genesis: genesis, lines: lines)
        state = s
        if let dev = s.devices[local.deviceID], dev.key == myKey, dev.revokedAt == nil, let m = dev.memberID,
           s.members[m].map({ $0.removedAt == nil }) == true {
            me = m
        } else {
            me = nil
        }
    }

    // MARK: Creating and joining

    private static func prepareDir(_ teamID: UUID) throws -> URL {
        let d = root.appendingPathComponent(teamID.uuidString.lowercased(), isDirectory: true)
        if FileManager.default.fileExists(atPath: d.appendingPathComponent("space.json").path) {
            throw TeamError("This Mac is already in that team.")
        }
        try FileManager.default.createDirectory(at: d.appendingPathComponent("mirror", isDirectory: true), withIntermediateDirectories: true)
        return d
    }

    private static func saveKey(_ key: P256.Signing.PrivateKey, in d: URL) throws {
        let url = d.appendingPathComponent("device.key")
        try key.rawRepresentation.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func teamFolder(for picked: URL) -> URL {
        if picked.lastPathComponent == folderName { return picked }
        if FileManager.default.fileExists(atPath: picked.appendingPathComponent("team.json").path) { return picked }
        return picked.appendingPathComponent(folderName, isDirectory: true)
    }

    static func readGenesis(at folder: URL) -> TeamGenesis? {
        var result: TeamGenesis?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder.appendingPathComponent("team.json"), options: [], error: &err) { u in
            result = (try? Data(contentsOf: u)).flatMap(TeamGenesis.parse)
        }
        return result
    }

    static func create(name: String, myName: String, picked: URL) throws -> TeamSpace {
        let folder = teamFolder(for: picked)
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("team.json").path) {
            throw TeamError("That folder already holds a team. Use Join instead.")
        }
        for sub in ["log", "join"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
        let key = TeamCrypto.newKey()
        let device = UUID().uuidString.lowercased()
        let deviceName = Host.current().localizedName ?? "Mac"
        let g = TeamGenesis(teamID: UUID(), name: name, ownerID: UUID(), ownerName: myName, ownerDevice: device,
                            ownerDeviceName: deviceName, key: TeamCrypto.publicKeyString(key),
                            created: (Date().timeIntervalSince1970 * 1000).rounded() / 1000)
        guard let text = g.encoded(signedWith: key) else { throw TeamError("Could not sign the team file.") }
        let d = try prepareDir(g.teamID)
        try Data((text + "\n").utf8).write(to: folder.appendingPathComponent("team.json"), options: .withoutOverwriting)
        try Data((text + "\n").utf8).write(to: d.appendingPathComponent("team.json"), options: .atomic)
        try saveKey(key, in: d)
        let l = Local(teamID: g.teamID, folderPath: folder.path, deviceID: device, hardwareID: SyncEngine.hardwareUUID(),
                      deviceName: deviceName, myName: myName)
        try Store.encoder.encode(l).write(to: d.appendingPathComponent("space.json"), options: .atomic)
        guard let space = TeamSpace(dir: d) else { throw TeamError("Could not open the new team.") }
        return space
    }

    static func join(picked: URL, myName: String, existing: UUID?) throws -> TeamSpace {
        let folder = teamFolder(for: picked)
        guard let g = readGenesis(at: folder) else {
            throw TeamError("No readable team in that folder. Ask the owner to share the folder that holds team.json, and wait until it has downloaded.")
        }
        let d = try prepareDir(g.teamID)
        let key = TeamCrypto.newKey()
        let device = UUID().uuidString.lowercased()
        let deviceName = Host.current().localizedName ?? "Mac"
        try FileManager.default.copyItem(at: folder.appendingPathComponent("team.json"), to: d.appendingPathComponent("team.json"))
        try saveKey(key, in: d)
        var fields: [String: Any] = ["app": "TimeCraft", "join": 1, "team": g.teamID.uuidString.lowercased(), "d": device,
                                     "name": myName, "deviceName": deviceName, "key": TeamCrypto.publicKeyString(key),
                                     "t": (Date().timeIntervalSince1970 * 1000).rounded() / 1000]
        if let existing {
            fields["member"] = existing.uuidString.lowercased()
            fields["proof"] = TeamCrypto.sign(TeamDevice.proofText(team: g.teamID, member: existing, device: device), with: key)
        }
        guard let payload = TeamCrypto.payload(fields), let env = TeamCrypto.envelope(payload, key: key) else { throw TeamError("Could not sign the request.") }
        let joinDir = folder.appendingPathComponent("join", isDirectory: true)
        try FileManager.default.createDirectory(at: joinDir, withIntermediateDirectories: true)
        try Data((env + "\n").utf8).write(to: joinDir.appendingPathComponent(device + ".json"), options: .atomic)
        var l = Local(teamID: g.teamID, folderPath: folder.path, deviceID: device, hardwareID: SyncEngine.hardwareUUID(),
                      deviceName: deviceName, myName: myName)
        l.claimedMember = existing
        try Store.encoder.encode(l).write(to: d.appendingPathComponent("space.json"), options: .atomic)
        guard let space = TeamSpace(dir: d) else { throw TeamError("Could not open the team.") }
        return space
    }

    /// People in the folder before joining, for "I'm already a member".
    static func previewMembers(picked: URL) -> (TeamGenesis, [TeamMember])? {
        guard let r = TeamFolderReader.read(teamFolder(for: picked)) else { return nil }
        let s = TeamFold.fold(genesis: r.genesis, lines: r.lines)
        return (r.genesis, s.members.values.filter { $0.removedAt == nil }.sorted { $0.name < $1.name })
    }

    // MARK: Writing

    private func saveLocal() {
        do { try Store.encoder.encode(local).write(to: dir.appendingPathComponent("space.json"), options: .atomic) }
        catch { lastError = "Could not save team state: " + error.localizedDescription }
    }

    /// Signs and appends changes to this Mac's log. `rec` nil means deletion.
    @discardableResult
    func write(_ changes: [(kind: String, id: String, rec: Data?)]) -> Bool {
        guard !changes.isEmpty else { return true }
        let file = folderURL.appendingPathComponent("log", isDirectory: true).appendingPathComponent(local.deviceID + ".jsonl")
        var out: [String] = []
        for c in changes {
            let now = (Date().timeIntervalSince1970 * 1000).rounded() / 1000
            local.lastT = max(now, local.lastT + 0.001)
            var f: [String: Any] = ["d": local.deviceID, "k": c.kind, "id": c.id, "t": (local.lastT * 1000).rounded() / 1000]
            if let me { f["m"] = me.uuidString.lowercased() }
            if let rec = c.rec, let obj = try? JSONSerialization.jsonObject(with: rec) { f["rec"] = obj } else { f["del"] = true }
            guard let p = TeamCrypto.payload(f), let env = TeamCrypto.envelope(p, key: key) else { lastError = "Could not sign a change."; return false }
            out.append(env)
        }
        var body = out.joined(separator: "\n") + "\n"
        var coordError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &coordError) { u in
            do {
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: u.path) {
                    let h: [String: Any] = ["app": "TimeCraft", "hdr": "team1", "d": local.deviceID, "key": myKey,
                                            "n": local.deviceName, "team": id.uuidString.lowercased()]
                    guard let p = TeamCrypto.payload(h), let env = TeamCrypto.envelope(p, key: key) else { throw TeamError("Could not sign the log header.") }
                    body = env + "\n" + body
                    try Data(body.utf8).write(to: u, options: .atomic)
                } else {
                    let fh = try FileHandle(forWritingTo: u)
                    defer { try? fh.close() }
                    try fh.seekToEnd()
                    try fh.write(contentsOf: Data(body.utf8))
                }
            } catch { writeError = error }
        }
        if let e = coordError ?? writeError {
            lastError = "Could not write to the team folder: " + e.localizedDescription
            return false
        }
        saveLocal()
        return true
    }

    // MARK: Reading

    @discardableResult
    private func pull() -> Bool {
        let logDir = folderURL.appendingPathComponent("log", isDirectory: true)
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: logDir.path) }
        catch { lastError = "Could not read the team folder: " + error.localizedDescription; return false }
        let mirror = dir.appendingPathComponent("mirror", isDirectory: true)
        try? FileManager.default.createDirectory(at: mirror, withIntermediateDirectories: true)
        for name in names.sorted() where name.hasSuffix(".jsonl") {
            guard local.tampered[name] == nil else { continue }
            let device = String(name.dropLast(6)).lowercased()
            guard UUID(uuidString: device) != nil else { continue }
            let url = logDir.appendingPathComponent(name)
            var chunk: Data?
            var problem: String?
            let offset = local.offsets[name] ?? 0
            let tail = local.tails[name]
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in
                guard let fh = try? FileHandle(forReadingFrom: u) else { return }
                defer { try? fh.close() }
                let size = (try? fh.seekToEnd()) ?? 0
                if size < offset { problem = "got shorter"; return }
                if offset > 0, let tail {
                    let n = UInt64(min(64, offset))
                    try? fh.seek(toOffset: offset - n)
                    let before = (try? fh.read(upToCount: Int(n))) ?? Data()
                    if before.base64EncodedString() != tail { problem = "was rewritten"; return }
                }
                guard size > offset else { return }
                try? fh.seek(toOffset: offset)
                guard let bytes = try? fh.readToEnd(), let nl = bytes.lastIndex(of: UInt8(ascii: "\n")) else { return }
                chunk = Data(bytes[bytes.startIndex...nl])
            }
            if let problem {
                local.tampered[name] = "The log of \(deviceLabel(device)) \(problem). TimeCraft keeps what it already read and ignores this file."
                continue
            }
            guard let chunk, !chunk.isEmpty else { continue }
            var key = local.headerKeys[name]
            var accepted = Data()
            var seq = existingCount(name)
            var bad = 0
            for raw in chunk.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) where !raw.isEmpty {
                guard let env = TeamCrypto.open(Data(raw)) else { bad += 1; continue }
                if key == nil {
                    guard env.fields["hdr"] as? String == "team1", (env.fields["d"] as? String)?.lowercased() == device,
                          let k = env.fields["key"] as? String, TeamCrypto.verify(env.payload, signature: env.sig, key: k) else {
                        local.tampered[name] = "The log of \(device) has no valid header and is ignored."
                        break
                    }
                    key = k
                    local.headerKeys[name] = k
                    continue
                }
                guard let k = key, TeamCrypto.verify(env.payload, signature: env.sig, key: k) else { bad += 1; continue }
                seq += 1
                guard let l = TeamLine(fields: env.fields, device: device, key: k, seq: seq) else { bad += 1; seq -= 1; continue }
                lines.append(l)
                accepted.append(Data(raw))
                accepted.append(UInt8(ascii: "\n"))
            }
            if local.tampered[name] != nil { continue }
            if !accepted.isEmpty { appendMirror(mirror.appendingPathComponent(name), accepted) }
            if bad > 0 { local.badLines[name, default: 0] += bad }
            let newOffset = offset + UInt64(chunk.count)
            local.offsets[name] = newOffset
            let all = chunk.suffix(64)
            if all.count < 64 && offset > 0, let old = tail.flatMap({ Data(base64Encoded: $0) }) {
                local.tails[name] = (old + all).suffix(64).base64EncodedString()
            } else {
                local.tails[name] = Data(all).base64EncodedString()
            }
        }
        readRequests()
        return true
    }

    private var mirrorCounts: [String: Int] = [:]
    private func existingCount(_ name: String) -> Int {
        if let n = mirrorCounts[name] { return n }
        let n = lines.filter { $0.device + ".jsonl" == name }.map(\.seq).max() ?? 0
        mirrorCounts[name] = n
        return n
    }

    private func appendMirror(_ url: URL, _ data: Data) {
        let name = url.lastPathComponent
        mirrorCounts[name] = lines.filter { $0.device + ".jsonl" == name }.map(\.seq).max() ?? 0
        if let fh = try? FileHandle(forWritingTo: url) {
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: data)
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func readRequests() {
        let joinDir = folderURL.appendingPathComponent("join", isDirectory: true)
        var out: [TeamJoinRequest] = []
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: joinDir.path)) ?? []) where name.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: joinDir.appendingPathComponent(name)),
                  let r = TeamJoinRequest.parse(data, team: id), r.device + ".json" == name.lowercased() else { continue }
            out.append(r)
        }
        requests = out.sorted { $0.t < $1.t }
    }

    /// Requests nobody has answered yet.
    var openRequests: [TeamJoinRequest] {
        requests.filter { r in state?.devices[r.device] == nil && r.device != local.deviceID }
    }

    func deviceLabel(_ device: String) -> String {
        guard let s = state, let dev = s.devices[device] else { return "device " + device.prefix(8) }
        let who = dev.memberID.flatMap { s.members[$0]?.name } ?? "?"
        return dev.name.isEmpty ? who : "\(who) (\(dev.name))"
    }

    // MARK: Sync with this Mac's data

    private static let recordEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static func hash(_ d: Data) -> String {
        SHA256.hash(data: d).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func entryRecord(_ e: TimeEntry) -> Data? {
        var copy = e
        copy.diary = ""
        copy.rating = nil
        guard let raw = try? recordEncoder.encode(copy),
              var f = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return nil }
        f.removeValue(forKey: "diary")
        f.removeValue(forKey: "rating")
        return try? JSONSerialization.data(withJSONObject: f, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private struct Rec { var kind: String; var id: String; var json: Data; var key: String { kind + ":" + id } }

    private func records(of d: AppData) -> [Rec] {
        let team = Store.teamSlice(d, team: id)
        var out: [Rec] = []
        func add<T: Encodable & Identifiable>(_ kind: String, _ items: [T]) where T.ID == UUID {
            for i in items { if let j = try? Self.recordEncoder.encode(i) { out.append(Rec(kind: kind, id: i.id.uuidString.lowercased(), json: j)) } }
        }
        add("client", team.clients)
        add("project", team.projects)
        add("task", team.tasks)
        for e in team.entries { if let j = Self.entryRecord(e) { out.append(Rec(kind: "entry", id: e.id.uuidString.lowercased(), json: j)) } }
        return out
    }

    /// The records this Mac should hold for the team: its clients, the projects this person can log to,
    /// their tasks, and this person's own entries.
    private func desired(_ s: TeamState, current d: AppData) -> (clients: [Client], projects: [Project], tasks: [TaskItem], entries: [TimeEntry]) {
        guard let me else { return ([], [], [], []) }
        let projects = s.projects.values.filter { s.access(me, project: $0.id)?.canLog == true }
        let pids = Set(projects.map(\.id))
        let tasks = s.tasks.values.filter { pids.contains($0.projectID) }
        let tids = Set(tasks.map(\.id))
        let localEntries = Dictionary(d.entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let entries: [TimeEntry] = s.entries.values.filter { $0.memberID == me && tids.contains($0.taskID) }.map { e in
            var e = e
            if let l = localEntries[e.id] { e.diary = l.diary; e.rating = l.rating }
            return e
        }
        return (Array(s.clients.values), projects, tasks, entries)
    }

    private func allowed(_ r: Rec, _ s: TeamState, _ d: AppData, del: Bool) -> Bool {
        guard let me else { return false }
        if s.isAdmin(me) { return true }
        switch r.kind {
        case "entry":
            guard let e = d.entries.first(where: { $0.id.uuidString.lowercased() == r.id }) ?? s.entries[TeamState.entryKey(UUID(uuidString: r.id) ?? UUID(), me)] else { return del }
            // A task added in this same sync is not in the team's copy yet: look in this Mac's data too.
            let pid = s.project(ofTask: e.taskID) ?? d.tasks.first { $0.id == e.taskID }?.projectID
            return s.access(me, project: pid)?.canLog == true
        case "task":
            let existing = s.tasks[UUID(uuidString: r.id) ?? UUID()]
            let pid = d.tasks.first { $0.id.uuidString.lowercased() == r.id }?.projectID ?? existing?.projectID
            if s.access(me, project: pid) == .manager { return true }
            // The team's setting lets contributors add (not change or delete) tasks.
            return !del && existing == nil && s.settings.contributorsAddTasks && s.access(me, project: pid)?.canLog == true
        default:
            return false
        }
    }

    func pushHeldDeletionsAnyway() {
        allowMassDeleteOnce = true
        heldDeletions = nil
        syncNow()
    }

    /// Writes this Mac's changes to team records, reads everyone's logs, and brings this Mac's copy in line.
    /// Returns false when this Mac's changes could not be sent or the team folder could not be read.
    @discardableResult
    func syncNow() -> Bool {
        guard !syncing, !detached, genesis != nil else { return false }
        syncing = true
        defer { syncing = false }
        lastError = nil
        lastPushFailed = false
        let store = Store.shared
        let recovering = needsRecovery
        // Rebuilding: forget what was last applied, so nothing missing here reads as a deletion.
        if recovering { local.base = [:] }
        if let s = state, me != nil, !store.loadFailed, !recovering {
            let d = store.data
            var changes: [(kind: String, id: String, rec: Data?)] = []
            var reverted = 0
            var present = Set<String>()
            let order = ["client": 0, "project": 1, "task": 2, "entry": 3]
            var recs = records(of: d)
            recs.sort { (order[$0.kind] ?? 9) < (order[$1.kind] ?? 9) }
            for var r in recs {
                present.insert(r.key)
                if r.kind == "entry", var e = d.entries.first(where: { $0.id.uuidString.lowercased() == r.id }) {
                    // Fill in who and in which role before publishing.
                    if e.memberID == nil || e.roleID == nil {
                        e.memberID = me
                        if e.roleID == nil, let p = d.tasks.first(where: { $0.id == e.taskID })?.projectID {
                            e.roleID = s.assigns[TeamAssign.key(p, me!)]?.roleID
                        }
                        r.json = Self.entryRecord(e) ?? r.json
                    }
                }
                let h = Self.hash(r.json)
                guard local.base[r.key] != h else { continue }
                if allowed(r, s, d, del: false) { changes.append((r.kind, r.id, r.json)) } else { reverted += 1 }
            }
            var deletions = 0
            for key in local.base.keys.sorted() where !present.contains(key) {
                let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                let rec = Rec(kind: parts[0], id: parts[1], json: Data())
                if allowed(rec, s, d, del: true) { changes.append((parts[0], parts[1], nil)); deletions += 1 } else { reverted += 1 }
            }
            // Many deletions at once, or every team record this Mac knew: most likely damage, not a decision.
            let wipesAll = deletions > 1 && deletions == local.base.count
            if (deletions > 20 && deletions * 2 > local.base.count || wipesAll) && !allowMassDeleteOnce {
                heldDeletions = deletions
                lastError = "Team sync paused: this Mac would delete \(deletions) of \(local.base.count) team records."
                return false
            }
            allowMassDeleteOnce = false
            heldDeletions = nil
            if !changes.isEmpty && !write(changes) {
                lastPushFailed = true
                // Keep this Mac's edits: they stay in the app's data (and mine.json), the baseline
                // stays as it was, and they are sent again at the next sync.
                return false
            }
            if reverted > 0 {
                let text = "\(name): \(reverted) change(s) to team records were not allowed for you and were undone."
                lastError = text
                // The person is usually on another screen when this happens: show it in the main window too.
                store.lastError = text
            }
        }
        // Without a fresh read of the folder, the folded state may lack records this Mac just
        // sent; applying it would remove them here.
        guard pull() else { return false }
        refold()
        applyToStore()
        if recovering { finishRecovery() }
        local.lastSync = Date()
        lastSync = local.lastSync
        saveLocal()
        // Shared work that names this person becomes their entry now, and is sent at once.
        if let folded = state, !Store.shared.loadFailed, addSharedWork(folded) {
            syncing = false
            return syncNow()
        }
        return true
    }

    /// Turns shared work that names this person into their own entry (once, with an id that is the
    /// same on all their devices). An entry they deleted is not added again.
    @discardableResult
    private func addSharedWork(_ s: TeamState) -> Bool {
        guard let me else { return false }
        let store = Store.shared
        var d = store.data
        var done = Set(local.sharedDone ?? [])
        var added: [TeamSharedWork] = []
        for w in s.sharedWork.values.sorted(by: { $0.start < $1.start }) where w.attendees.contains(me) {
            let key = w.id.uuidString.lowercased()
            guard !done.contains(key), let p = s.project(ofTask: w.taskID), s.access(me, project: p)?.canLog == true,
                  d.tasks.contains(where: { $0.id == w.taskID }) else { continue }
            done.insert(key)
            // An entry older than the team's lock would be refused: add nothing and announce nothing.
            if s.settings.lockDays > 0, w.start < Date().addingTimeInterval(-Double(s.settings.lockDays) * 86400) { continue }
            let eid = TeamSharedWork.entryID(work: w.id, member: me)
            let slot = TeamState.entryKey(eid, me)
            guard s.entries[slot] == nil, s.stamps["entry:" + slot] == nil, !d.entries.contains(where: { $0.id == eid }) else { continue }
            var e = TimeEntry(id: eid, taskID: w.taskID, start: w.start, end: w.end, note: w.note)
            e.memberID = me
            e.roleID = s.assigns[TeamAssign.key(p, me)]?.roleID
            d.entries.append(e)
            if w.organizer != me { added.append(w) }
        }
        local.sharedDone = Array(done).sorted()
        saveLocal()
        guard d.entries.count != store.data.entries.count else { return false }
        store.data = d
        sharedAdded = Array((sharedAdded + added).suffix(20))
        return true
    }

    /// Logs work done together, once, for the people chosen. Managers may leave themselves out
    /// (logging for others); everyone else is always included.
    func logSharedWork(taskID: UUID, start: Date, end: Date, note: String, people: [UUID], includeMe: Bool = true) throws {
        guard let s = state, let me, let p = s.project(ofTask: taskID), s.access(me, project: p)?.canLog == true else {
            throw TeamError("You can log time only on projects you work on.")
        }
        guard end > start else { throw TeamError("The end must be after the start.") }
        let manager = s.access(me, project: p) == .manager
        var who = Set(people.filter { s.access($0, project: p)?.canLog == true })
        if includeMe || !manager { who.insert(me) } else { who.remove(me) }
        guard !who.isEmpty else { throw TeamError("Choose at least one person.") }
        if s.settings.lockDays > 0, start < Date().addingTimeInterval(-Double(s.settings.lockDays) * 86400) {
            throw TeamError("The team locks entries older than \(s.settings.lockDays) days, so this time cannot be logged. Ask an admin to change the lock in Team Settings.")
        }
        let w = TeamSharedWork(taskID: taskID, start: start, end: end, note: note, organizer: me,
                               attendees: who.sorted { $0.uuidString < $1.uuidString })
        guard write([("shared", w.id.uuidString.lowercased(), rec(w))]) else {
            throw TeamError(lastError ?? "The team folder could not be written.")
        }
        syncNow()
        // Say it worked only when the team has it (and this person's own time, if they took part).
        guard let after = state, after.sharedWork[w.id] != nil else {
            throw TeamError("The shared work was not accepted by the team. " + (lastError ?? ""))
        }
        if who.contains(me), after.entries[TeamState.entryKey(TeamSharedWork.entryID(work: w.id, member: me), me)] == nil {
            throw TeamError("The shared work was saved, but your own time has not reached the team folder yet. It is sent at the next sync. " + (lastError ?? ""))
        }
    }

    private func finishRecovery() {
        let store = Store.shared
        do { try TeamManager.saveSlices(store.data, force: id) }
        catch { lastError = "Could not save this Mac's copy of the team: " + error.localizedDescription; return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(Self.recoverMarker))
        let text = "\(name): this Mac's copy of the team could not be read, so it was rebuilt from the team folder. Nothing was deleted from the team. Changes not yet sent from this Mac, and private diary notes on team entries, may be missing; an unreadable copy is kept in the team's folder in TimeCraft's support folder."
        lastError = text
        store.lastError = text
    }

    /// Replaces this team's records in the app's data with what the team folder says.
    func applyToStore() {
        let store = Store.shared
        guard let s = state, !store.loadFailed else { return }
        var d = store.data
        let want = desired(s, current: d)
        let teamProjects = Set(d.projects.filter { $0.teamID == id }.map(\.id))
        let teamTasks = Set(d.tasks.filter { teamProjects.contains($0.projectID) }.map(\.id))
        d.clients.removeAll { $0.teamID == id }
        d.projects.removeAll { $0.teamID == id }
        d.tasks.removeAll { teamProjects.contains($0.projectID) }
        d.entries.removeAll { teamTasks.contains($0.taskID) }
        d.clients += want.clients.sorted { $0.name < $1.name }
        d.projects += want.projects.sorted { $0.createdAt < $1.createdAt }
        d.tasks += want.tasks.sorted { $0.createdAt < $1.createdAt }
        d.entries += want.entries.sorted { $0.start < $1.start }
        var base: [String: String] = [:]
        for r in records(of: d) { base[r.key] = Self.hash(r.json) }
        local.base = base
        if !Self.sameTeamSlice(store.data, d, team: id) { store.data = d }
    }

    private static func sameTeamSlice(_ a: AppData, _ b: AppData, team: UUID) -> Bool {
        let x = Store.teamSlice(a, team: team), y = Store.teamSlice(b, team: team)
        guard let ex = try? recordEncoder.encode(x), let ey = try? recordEncoder.encode(y) else { return false }
        return ex == ey
    }

    /// Drops what this team put into the app's data (after leaving).
    func removeFromStore(keepMine: Bool) {
        let store = Store.shared
        var d = store.data
        let slice = Store.teamSlice(d, team: id)
        let pids = Set(slice.projects.map(\.id)), tids = Set(slice.tasks.map(\.id))
        d.clients.removeAll { $0.teamID == id }
        d.projects.removeAll { pids.contains($0.id) }
        d.tasks.removeAll { pids.contains($0.projectID) }
        d.entries.removeAll { tids.contains($0.taskID) }
        if keepMine, !slice.entries.isEmpty {
            // Copy this person's hours into personal projects with new ids, so they never clash with the team's.
            var clientMap: [UUID: UUID] = [:], projectMap: [UUID: UUID] = [:], taskMap: [UUID: UUID] = [:]
            let usedTasks = Set(slice.entries.map(\.taskID))
            let usedProjects = Set(slice.tasks.filter { usedTasks.contains($0.id) }.map(\.projectID))
            for p in slice.projects where usedProjects.contains(p.id) {
                var np = p
                np.id = UUID()
                np.teamID = nil
                np.name = p.name + " (" + name + ")"
                if let c = p.clientID, let client = slice.clients.first(where: { $0.id == c }) {
                    if clientMap[c] == nil {
                        var nc = client
                        nc.id = UUID()
                        nc.teamID = nil
                        clientMap[c] = nc.id
                        d.clients.append(nc)
                    }
                    np.clientID = clientMap[c]
                } else { np.clientID = nil }
                projectMap[p.id] = np.id
                d.projects.append(np)
            }
            // Keep what the hours were worth: each copied task gets the rate its entries had in the team
            // (a role's own rate wins). Entries of one task at different rates go to one task per rate.
            func rate(_ e: TimeEntry) -> Double {
                let t = slice.tasks.first { $0.id == e.taskID }
                return state?.roleRate(e) ?? t?.hourlyRate ?? slice.projects.first { $0.id == t?.projectID }?.defaultHourlyRate ?? 0
            }
            var rateTask: [String: UUID] = [:]
            for t in slice.tasks where usedTasks.contains(t.id) {
                let rates = Array(Set(slice.entries.filter { $0.taskID == t.id }.map(rate))).sorted()
                for (n, r) in rates.enumerated() {
                    var nt = t
                    nt.id = UUID()
                    nt.projectID = projectMap[t.projectID] ?? t.projectID
                    nt.hourlyRate = r
                    if n > 0 {
                        let role = slice.entries.first { $0.taskID == t.id && rate($0) == r }?.roleID.flatMap { state?.roles[$0]?.name }
                        nt.name = t.name + " (" + (role ?? Formatting.money(r, currency: store.data.settings.currencyCode) + "/h") + ")"
                    }
                    rateTask["\(t.id.uuidString):\(r)"] = nt.id
                    if n == 0 { taskMap[t.id] = nt.id }
                    d.tasks.append(nt)
                }
            }
            for e in slice.entries {
                var ne = e
                ne.id = UUID()
                ne.taskID = rateTask["\(e.taskID.uuidString):\(rate(e))"] ?? taskMap[e.taskID] ?? e.taskID
                ne.memberID = nil
                ne.roleID = nil
                if ne.end == nil { ne.end = Date() }
                d.entries.append(ne)
            }
        }
        store.data = d
    }

    // MARK: Admin actions

    private func rec<T: Encodable>(_ v: T) -> Data? { try? Self.recordEncoder.encode(v) }

    func approve(_ r: TeamJoinRequest, newMember: TeamMember?, assigns: [TeamAssign]) {
        var changes: [(kind: String, id: String, rec: Data?)] = []
        let memberID: UUID
        if let m = newMember {
            memberID = m.id
            changes.append(("member", m.id.uuidString.lowercased(), rec(m)))
        } else if let existing = r.member {
            memberID = existing
        } else { return }
        var dev = TeamDevice(id: r.device, memberID: memberID, key: r.key, name: r.deviceName)
        if r.member == memberID { dev.proof = r.proof }
        changes.append(("device", r.device, rec(dev)))
        for a in assigns { changes.append(("assign", a.id, rec(a))) }
        write(changes)
        syncNow()
    }

    func refuse(_ r: TeamJoinRequest) {
        var dev = TeamDevice(id: r.device, memberID: nil, key: r.key, name: r.deviceName)
        dev.revokedAt = Date()
        write([("device", r.device, rec(dev))])
        syncNow()
    }

    func revokeDevice(_ dev: TeamDevice) {
        var d = dev
        d.revokedAt = Date()
        write([("device", d.id, rec(d))])
        syncNow()
    }

    func save(member: TeamMember) { write([("member", member.id.uuidString.lowercased(), rec(member))]); syncNow() }
    func save(role: TeamRole) { write([("role", role.id.uuidString.lowercased(), rec(role))]); syncNow() }
    func save(settings: TeamSettings) { write([("team", id.uuidString.lowercased(), rec(settings))]); syncNow() }
    func save(assign: TeamAssign) { write([("assign", assign.id, rec(assign))]); syncNow() }
    func remove(assign: TeamAssign) { write([("assign", assign.id, nil)]); syncNow() }

    /// Moves a personal project, its tasks and this person's entries on it into the team.
    func share(projectID: UUID) throws {
        guard isAdmin, let me else { throw TeamError("Only the owner or an admin can add projects to the team.") }
        let store = Store.shared
        guard store.backupNow() else { throw TeamError("Backup failed. Nothing was moved.") }
        var d = store.data
        guard let i = d.projects.firstIndex(where: { $0.id == projectID }), d.projects[i].teamID == nil else { return }
        if let c = d.projects[i].clientID, let client = d.clients.first(where: { $0.id == c }), client.teamID != id {
            // Personal clients stay personal: the team gets its own copy.
            if let existing = d.clients.first(where: { $0.teamID == id && $0.name == client.name }) {
                d.projects[i].clientID = existing.id
            } else {
                var copy = client
                copy.id = UUID()
                copy.teamID = id
                d.clients.append(copy)
                d.projects[i].clientID = copy.id
            }
        }
        d.projects[i].teamID = id
        let tids = Set(d.tasks.filter { $0.projectID == projectID }.map(\.id))
        for j in d.entries.indices where tids.contains(d.entries[j].taskID) { d.entries[j].memberID = me }
        let before = store.data
        store.data = d
        store.saveNow()
        // The project leaves the personal data only once the team folder has taken it.
        if !syncNow() && lastPushFailed {
            store.data = before
            store.saveNow()
            throw TeamError("The project stays personal: " + (lastError ?? "the team folder could not be written."))
        }
        write([("assign", TeamAssign.key(projectID, me), rec(TeamAssign(projectID: projectID, memberID: me, access: .manager, roleID: nil)))])
    }

    /// Creates a new team project with this person as its manager.
    func createProject(_ p: Project) {
        guard isAdmin, let me else { return }
        var p = p
        p.teamID = id
        write([("project", p.id.uuidString.lowercased(), rec(p)),
               ("assign", TeamAssign.key(p.id, me), rec(TeamAssign(projectID: p.id, memberID: me, access: .manager, roleID: nil)))])
        syncNow()
    }

    func deleteLocalFiles() {
        let gone = TeamSpace.root.deletingLastPathComponent().appendingPathComponent("teams-left", isDirectory: true)
        try? FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: dir, to: gone.appendingPathComponent(id.uuidString.lowercased() + "-" + String(Int(Date().timeIntervalSince1970))))
    }

    var problems: [String] {
        var out = Array(local.tampered.values).sorted()
        for (file, n) in local.badLines.sorted(by: { $0.key < $1.key }) where n > 0 {
            out.append("\(n) line(s) in the log of \(deviceLabel(String(file.dropLast(6)))) had a bad signature and were skipped.")
        }
        if let s = state, !s.rejected.isEmpty {
            out.append("\(s.rejected.count) change(s) were refused by the team's permissions.")
        }
        return out
    }
}

struct TeamError: LocalizedError {
    var message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// All the teams on this Mac.
final class TeamManager: ObservableObject {
    static let shared = TeamManager()
    @Published private(set) var spaces: [TeamSpace] = []
    private var timer: Timer?

    private init() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: TeamSpace.root, includingPropertiesForKeys: nil)) ?? []
        spaces = dirs.compactMap { TeamSpace(dir: $0) }.sorted { $0.name < $1.name }
    }

    func space(_ id: UUID?) -> TeamSpace? { spaces.first { $0.id == id } }

    /// Whether this Mac may rename, archive or delete the project (personal projects: always; team projects: admins).
    static func canChange(project p: Project) -> Bool {
        guard let team = p.teamID else { return true }
        guard let space = shared.space(team), let s = space.state else { return false }
        return s.isAdmin(space.me)
    }

    /// Whether this Mac may add tasks to the project (managers; contributors too when the team allows it).
    static func canAddTasks(project p: Project) -> Bool {
        guard let team = p.teamID else { return true }
        guard let space = shared.space(team), let s = space.state else { return false }
        let a = s.access(space.me, project: p.id)
        return a == .manager || (s.settings.contributorsAddTasks && a?.canLog == true)
    }

    /// Whether this Mac may add or change tasks in the project (team projects: admins and project managers).
    static func canChangeTasks(project p: Project) -> Bool {
        guard let team = p.teamID else { return true }
        guard let space = shared.space(team), let s = space.state else { return false }
        return s.access(space.me, project: p.id) == .manager
    }

    /// The entry's team role rate, when the role has its own rate.
    static func roleRate(_ e: TimeEntry, team: UUID?) -> Double? {
        guard let team else { return nil }
        return shared.space(team)?.state?.roleRate(e)
    }

    func start() {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.syncAll()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.syncAll() }
        timer?.tolerance = 3
        syncAll()
    }

    func syncAll() { for s in spaces { s.syncNow() } }

    /// After every save: send this Mac's team changes right away.
    func localChanged() {
        for s in spaces where s.me != nil { s.syncNow() }
    }

    func add(_ s: TeamSpace) {
        spaces.append(s)
        spaces.sort { $0.name < $1.name }
        s.syncNow()
    }

    func leave(_ s: TeamSpace, keepMine: Bool) throws {
        // A timer left running would keep running in the team's records: stop it and send the stop first.
        let store = Store.shared
        let running = store.data.entries.filter { $0.isRunning && store.teamID(forTask: $0.taskID) == s.id }
        if !running.isEmpty {
            for e in running { store.stop(entryID: e.id, prompt: false) }
            store.saveNow()
        }
        // Always send what is waiting (a stop from an earlier try may not have been written), then check the
        // team's own copy: leaving with a timer still running there would leave it running for good.
        let synced = s.syncNow()
        let stillRunning = s.state?.entries.values.contains { $0.memberID == s.me && $0.isRunning } ?? false
        if stillRunning || (!synced && !running.isEmpty) {
            throw TeamError("Your timer was stopped here, but the stop has not reached the team folder yet, so this Mac is still in \(s.name). Try again when the folder is available. " + (s.lastError ?? ""))
        }
        // Stop this team's sync before its records leave the app's data. Otherwise the save below
        // starts a team sync that reads the missing records as deletions: an admin's would be sent
        // to the team folder, and a member's would be "undone" by putting the projects back.
        spaces.removeAll { $0.id == s.id }
        s.detached = true
        Store.shared.backupNow()
        s.removeFromStore(keepMine: keepMine)
        Store.shared.saveNow()
        s.deleteLocalFiles()
    }

    // MARK: Local copies (no singleton: Store calls these while it starts)

    /// Team records kept on this Mac (with private diary text), merged into the data at launch.
    static func localSlices() -> [AppData] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: TeamSpace.root, includingPropertiesForKeys: nil)) ?? []
        let fm = FileManager.default
        return dirs.compactMap { d in
            let mine = d.appendingPathComponent("mine.json")
            guard fm.fileExists(atPath: d.appendingPathComponent("space.json").path), fm.fileExists(atPath: mine.path) else { return nil }
            if let raw = try? Data(contentsOf: mine), let slice = readSlice(raw, dir: d) { return slice }
            // Unreadable: keep it for the person, and make this team rebuild from its folder
            // instead of reading the missing records as deletions.
            try? fm.moveItem(at: mine, to: d.appendingPathComponent("mine.json.unreadable-\(Int(Date().timeIntervalSince1970))"))
            try? Data().write(to: d.appendingPathComponent(TeamSpace.recoverMarker))
            return nil
        }
    }

    /// mine.json holds its records and their checksum in one file, written in one atomic step:
    /// `{"format": 2, "sha256": "<hex of payload bytes>", "payload": "<the records as JSON text>"}`.
    /// A crash leaves either the last complete copy or the new one, never a mismatched pair.
    static let sliceFormat = 2
    /// Written next to mine.json by 855c7be only; read for those copies, never written now.
    static let checksumFile = "mine.json.sha256"
    static func checksum(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    static func encodeSlice(_ slice: AppData) throws -> Data {
        let payload = try Store.encoder.encode(slice)
        let envelope: [String: Any] = ["format": sliceFormat, "sha256": checksum(payload), "payload": String(decoding: payload, as: UTF8.self)]
        return try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
    }

    /// The records in a copy, or nil when it is damaged (and must be rebuilt from the team folder).
    static func readSlice(_ raw: Data, dir: URL) -> AppData? {
        guard let obj = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return nil }
        if obj["format"] != nil {
            // Written by TimeCraft and unchanged since: trust it, even when the person deleted everything in it.
            guard (obj["format"] as? Int) == sliceFormat, let text = obj["payload"] as? String, let sum = obj["sha256"] as? String else { return nil }
            let payload = Data(text.utf8)
            guard checksum(payload) == sum,
                  let inner = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
                  ["projects", "tasks", "entries"].allSatisfy({ inner[$0] is [Any] }) else { return nil }
            return try? Store.decoder.decode(AppData.self, from: payload)
        }
        // Older copies: plain records.
        guard let slice = try? Store.decoder.decode(AppData.self, from: raw), !sliceLooksDamaged(raw: raw, slice: slice, dir: dir) else { return nil }
        return slice
    }

    static func sliceLooksDamaged(raw: Data, slice: AppData, dir: URL) -> Bool {
        guard let obj = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              ["projects", "tasks", "entries"].allSatisfy({ obj[$0] is [Any] }) else { return true }
        // Written by TimeCraft and unchanged since: trust it, even when the person deleted everything in it.
        if let sum = try? String(contentsOf: dir.appendingPathComponent(checksumFile), encoding: .utf8) {
            return sum.trimmingCharacters(in: .whitespacesAndNewlines) != checksum(raw)
        }
        // Older copies have no checksum: fall back to looking for records this Mac had synced before.
        let space = (try? Data(contentsOf: dir.appendingPathComponent("space.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let base = (space?["base"] as? [String: Any])?.keys.map { $0 } ?? []
        func had(_ kind: String) -> Bool { base.contains { $0.hasPrefix(kind + ":") } }
        let team = UUID(uuidString: dir.lastPathComponent)
        if had("project") && !slice.projects.contains(where: { $0.teamID == team }) { return true }
        if had("task") && slice.tasks.isEmpty { return true }
        if had("entry") && slice.entries.isEmpty { return true }
        return false
    }

    /// `force`: write this team's copy even when it holds nothing (after rebuilding it).
    static func saveSlices(_ d: AppData, force: UUID? = nil) throws {
        let teams = Set(d.projects.compactMap(\.teamID) + d.clients.compactMap(\.teamID))
        let dirs = (try? FileManager.default.contentsOfDirectory(at: TeamSpace.root, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs {
            guard let team = UUID(uuidString: dir.lastPathComponent),
                  FileManager.default.fileExists(atPath: dir.appendingPathComponent("space.json").path) else { continue }
            var slice = Store.teamSlice(d, team: team)
            slice.settings = AppSettings()
            // A team waiting to be rebuilt keeps no copy until it is rebuilt (an empty one would hide the problem).
            if team != force && FileManager.default.fileExists(atPath: dir.appendingPathComponent(TeamSpace.recoverMarker).path) { continue }
            if team != force && !teams.contains(team) && !FileManager.default.fileExists(atPath: dir.appendingPathComponent("mine.json").path) { continue }
            // Records and checksum in one atomic write: at launch the checksum tells a real edit (even one
            // that leaves the copy empty) from a damaged file.
            try encodeSlice(slice).write(to: dir.appendingPathComponent("mine.json"), options: .atomic)
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(checksumFile))
        }
    }
}

/// Reads a whole team folder in one go (joining, tests, and other apps' fixtures).
enum TeamFolderReader {
    struct Result {
        var genesis: TeamGenesis
        var lines: [TeamLine]
        /// Lines whose signature did not match their file's header, and files with no valid header.
        var bad: Int
    }

    static func read(_ folder: URL) -> Result? {
        guard let g = TeamSpace.readGenesis(at: folder) else { return nil }
        var all: [TeamLine] = []
        var bad = 0
        let logDir = folder.appendingPathComponent("log", isDirectory: true)
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: logDir.path)) ?? []).sorted() where name.hasSuffix(".jsonl") {
            guard let data = try? Data(contentsOf: logDir.appendingPathComponent(name)) else { continue }
            let device = String(name.dropLast(6)).lowercased()
            var headerKey: String?
            var seq = 0
            for raw in data.split(separator: UInt8(ascii: "\n")) where !raw.isEmpty {
                guard let env = TeamCrypto.open(Data(raw)) else { bad += 1; continue }
                guard let k = headerKey else {
                    guard env.fields["hdr"] as? String == "team1", (env.fields["d"] as? String)?.lowercased() == device,
                          let k = env.fields["key"] as? String, TeamCrypto.verify(env.payload, signature: env.sig, key: k) else { bad += 1; break }
                    headerKey = k
                    continue
                }
                guard TeamCrypto.verify(env.payload, signature: env.sig, key: k) else { bad += 1; continue }
                seq += 1
                guard let l = TeamLine(fields: env.fields, device: device, key: k, seq: seq) else { bad += 1; seq -= 1; continue }
                all.append(l)
            }
        }
        return Result(genesis: g, lines: all, bad: bad)
    }

    /// A summary both apps compute the same way; shared fixtures compare it.
    static func summary(_ s: TeamState, bad: Int) -> [String: Any] {
        func iso(_ d: Date?) -> Any { d.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull() }
        var members: [String: Any] = [:]
        for m in s.members.values { members[m.id.uuidString.lowercased()] = ["level": m.level.rawValue, "removed": m.removedAt != nil, "name": m.name] }
        var devices: [String: Any] = [:]
        for d in s.devices.values { devices[d.id] = ["member": d.memberID?.uuidString.lowercased() as Any? ?? NSNull(), "revoked": d.revokedAt != nil] }
        var projects: [String: Any] = [:]
        for p in s.projects.values { projects[p.id.uuidString.lowercased()] = p.name }
        var tasks: [String: Any] = [:]
        for t in s.tasks.values { tasks[t.id.uuidString.lowercased()] = t.name }
        var assigns: [String: Any] = [:]
        for (k, a) in s.assigns { assigns[k] = ["access": a.access.rawValue, "role": a.roleID?.uuidString.lowercased() as Any? ?? NSNull()] }
        var entries: [String: Any] = [:]
        for (k, e) in s.entries { entries[k] = ["note": e.note, "start": iso(e.start), "end": iso(e.end), "role": e.roleID?.uuidString.lowercased() as Any? ?? NSNull()] }
        let settings: [String: Any] = ["name": s.settings.name, "membersSeeAll": s.settings.membersSeeAll, "notesVisible": s.settings.notesVisible, "lockDays": s.settings.lockDays]
        return ["team": s.genesis.teamID.uuidString.lowercased(), "members": members, "devices": devices, "projects": projects,
                "tasks": tasks, "assigns": assigns, "entries": entries, "settings": settings, "rejected": s.rejected.count, "bad": bad]
    }
}
