import Foundation
import CryptoKit

// Team Space core: records, signatures and the deterministic fold that turns every device's signed
// change log into one team state. No UI and no file watching here (see TeamSync.swift).
// The rules are specified in TEAM_FORMAT.md; the Windows app implements the same fold.

enum TeamLevel: String, Codable, CaseIterable, Identifiable {
    case owner, admin, member, viewer, removed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .owner: return "Owner"
        case .admin: return "Admin"
        case .member: return "Member"
        case .viewer: return "Viewer"
        case .removed: return "Removed"
        }
    }
    var isAdmin: Bool { self == .owner || self == .admin }
}

enum ProjectAccess: String, Codable, CaseIterable, Identifiable {
    case manager, contributor, viewer
    var id: String { rawValue }
    var label: String {
        switch self {
        case .manager: return "Manager"
        case .contributor: return "Contributor"
        case .viewer: return "Viewer"
        }
    }
    var canLog: Bool { self != .viewer }
}

struct TeamMember: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var colorHex: String = "#0E9F9A"
    var level: TeamLevel = .member
    /// Show this person's running timer to the team.
    var shareLive: Bool = true
    /// Lines this person signed after this time are not accepted (set when removed).
    var removedAt: Date?

    init(id: UUID, name: String, colorHex: String = "#0E9F9A", level: TeamLevel = .member) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.level = level
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#0E9F9A"
        level = (try? c.decodeIfPresent(TeamLevel.self, forKey: .level)) ?? .member
        shareLive = try c.decodeIfPresent(Bool.self, forKey: .shareLive) ?? true
        removedAt = try c.decodeIfPresent(Date.self, forKey: .removedAt)
    }
}

/// Binds one device's public signing key to a member. A device with no member and a revocation time is a refused request.
struct TeamDevice: Codable, Identifiable, Hashable {
    var id: String          // device id (lowercase UUID), also its log file name
    var memberID: UUID?
    var key: String         // base64 of the P-256 public key, X9.63 uncompressed (65 bytes)
    var name: String = ""
    var revokedAt: Date?
    /// When a member approves their own new device: the new device's signature over
    /// `TeamDevice.proofText`, copied from its join request, so nobody can claim someone else's device.
    var proof: String?

    static func proofText(team: UUID, member: UUID, device: String) -> String {
        "TimeCraft team device\n" + team.uuidString.lowercased() + "\n" + member.uuidString.lowercased() + "\n" + device
    }

    init(id: String, memberID: UUID?, key: String, name: String, revokedAt: Date? = nil) {
        self.id = id
        self.memberID = memberID
        self.key = key
        self.name = name
        self.revokedAt = revokedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id).lowercased()
        memberID = try c.decodeIfPresent(UUID.self, forKey: .memberID)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        revokedAt = try c.decodeIfPresent(Date.self, forKey: .revokedAt)
        proof = try c.decodeIfPresent(String.self, forKey: .proof)
    }
}

/// A job role chosen by the team (Designer, Developer, QA...). Every team entry records the role it was done in.
struct TeamRole: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var colorHex: String = "#4338CA"
    /// Overrides task and project rates in team reports when set.
    var hourlyRate: Double?
    var archived = false

    init(id: UUID = UUID(), name: String, colorHex: String = "#4338CA", hourlyRate: Double? = nil) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.hourlyRate = hourlyRate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#4338CA"
        hourlyRate = try c.decodeIfPresent(Double.self, forKey: .hourlyRate)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
    }
}

/// Work done together (a meeting, an off-site event, a trip to a government office) logged once for
/// everyone on the project or the people chosen. Entries stay each
/// person's own and are signed by them: every attendee's app adds the time to its own record.
struct TeamSharedWork: Codable, Identifiable, Hashable {
    var id = UUID()
    var taskID: UUID
    var start: Date
    var end: Date
    var note = ""
    var organizer: UUID
    var attendees: [UUID]

    init(id: UUID = UUID(), taskID: UUID, start: Date, end: Date, note: String, organizer: UUID, attendees: [UUID]) {
        self.id = id
        self.taskID = taskID
        self.start = start
        self.end = end
        self.note = note
        self.organizer = organizer
        self.attendees = attendees
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        taskID = try c.decode(UUID.self, forKey: .taskID)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        organizer = try c.decode(UUID.self, forKey: .organizer)
        attendees = try c.decodeIfPresent([UUID].self, forKey: .attendees) ?? []
    }

    /// The id of one person's entry for this shared work: the same on all their devices (and on Windows),
    /// so the time is added once. SHA-256 of "shared:<id>:<member>", first 16 bytes as a version-4 UUID.
    static func entryID(work: UUID, member: UUID) -> UUID {
        var b = Array(SHA256.hash(data: Data(("shared:" + work.uuidString.lowercased() + ":" + member.uuidString.lowercased()).utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x40
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// One person on one team project. Its record id is "<projectID>_<memberID>" (lowercase).
struct TeamAssign: Codable, Hashable, Identifiable {
    var projectID: UUID
    var memberID: UUID
    var access: ProjectAccess = .contributor
    var roleID: UUID?

    var id: String { TeamAssign.key(projectID, memberID) }
    static func key(_ p: UUID, _ m: UUID) -> String { p.uuidString.lowercased() + "_" + m.uuidString.lowercased() }

    private enum CodingKeys: String, CodingKey { case projectID, memberID, access, roleID }

    init(projectID: UUID, memberID: UUID, access: ProjectAccess, roleID: UUID?) {
        self.projectID = projectID
        self.memberID = memberID
        self.access = access
        self.roleID = roleID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectID = try c.decode(UUID.self, forKey: .projectID)
        memberID = try c.decode(UUID.self, forKey: .memberID)
        access = (try? c.decodeIfPresent(ProjectAccess.self, forKey: .access)) ?? .contributor
        roleID = try c.decodeIfPresent(UUID.self, forKey: .roleID)
    }
}

/// Team-wide settings. Its record id is the team id.
struct TeamSettings: Codable, Hashable {
    var name: String
    /// Contributors see everyone's entries on their projects (Owner, Admin, Manager and Viewer always do).
    var membersSeeAll = true
    var notesVisible = true
    /// Entries that started more than this many days before a change are locked. 0 = no lock.
    var lockDays = 0
    /// Contributors may add new tasks to their projects (changing or deleting tasks stays with managers).
    var contributorsAddTasks = false

    init(name: String) { self.name = name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        membersSeeAll = try c.decodeIfPresent(Bool.self, forKey: .membersSeeAll) ?? true
        notesVisible = try c.decodeIfPresent(Bool.self, forKey: .notesVisible) ?? true
        lockDays = try c.decodeIfPresent(Int.self, forKey: .lockDays) ?? 0
        contributorsAddTasks = try c.decodeIfPresent(Bool.self, forKey: .contributorsAddTasks) ?? false
    }
}

// MARK: Signing

enum TeamCrypto {
    static func newKey() -> P256.Signing.PrivateKey { P256.Signing.PrivateKey() }

    static func publicKeyString(_ key: P256.Signing.PrivateKey) -> String {
        key.publicKey.x963Representation.base64EncodedString()
    }

    /// Signs the exact UTF-8 bytes of `payload` (ECDSA P-256 with SHA-256, 64-byte r||s, base64).
    static func sign(_ payload: String, with key: P256.Signing.PrivateKey) -> String? {
        (try? key.signature(for: Data(payload.utf8)))?.rawRepresentation.base64EncodedString()
    }

    static func verify(_ payload: String, signature: String, key: String) -> Bool {
        guard let k = Data(base64Encoded: key), let pub = try? P256.Signing.PublicKey(x963Representation: k),
              let s = Data(base64Encoded: signature), let sig = try? P256.Signing.ECDSASignature(rawRepresentation: s) else { return false }
        return pub.isValidSignature(sig, for: Data(payload.utf8))
    }

    /// Short code people compare by eye: first 8 hex digits of SHA-256 of the key, as "4F2A-91C0".
    static func shortCode(_ key: String) -> String {
        guard let k = Data(base64Encoded: key) else { return "????-????" }
        let hex = SHA256.hash(data: k).prefix(4).map { String(format: "%02X", $0) }.joined()
        return String(hex.prefix(4)) + "-" + String(hex.suffix(4))
    }

    /// {"p":"<payload>","s":"<signature>"} on one line.
    static func envelope(_ payload: String, key: P256.Signing.PrivateKey) -> String? {
        guard let s = sign(payload, with: key),
              let data = try? JSONSerialization.data(withJSONObject: ["p": payload, "s": s], options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Splits an envelope into its payload string, the parsed payload, and the signature.
    static func open(_ line: Data) -> (payload: String, fields: [String: Any], sig: String)? {
        guard let outer = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let p = outer["p"] as? String, let s = outer["s"] as? String,
              let fields = (try? JSONSerialization.jsonObject(with: Data(p.utf8))) as? [String: Any] else { return nil }
        return (p, fields, s)
    }

    static func payload(_ fields: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: Lines and the fold

/// The genesis record in team.json, signed by the owner's first device.
struct TeamGenesis: Equatable {
    var teamID: UUID
    var name: String
    var ownerID: UUID
    var ownerName: String
    var ownerDevice: String
    var ownerDeviceName: String
    var key: String
    var created: Double

    static func parse(_ data: Data) -> TeamGenesis? {
        let trimmed = data.split(separator: UInt8(ascii: "\n")).first.map { Data($0) } ?? data
        guard let env = TeamCrypto.open(trimmed), env.fields["app"] as? String == "TimeCraft",
              (env.fields["team"] as? Int) == 1,
              let id = (env.fields["id"] as? String).flatMap(UUID.init(uuidString:)),
              let owner = (env.fields["owner"] as? String).flatMap(UUID.init(uuidString:)),
              let device = env.fields["ownerDevice"] as? String,
              let key = env.fields["key"] as? String,
              TeamCrypto.verify(env.payload, signature: env.sig, key: key) else { return nil }
        return TeamGenesis(teamID: id, name: env.fields["name"] as? String ?? "Team", ownerID: owner,
                           ownerName: env.fields["ownerName"] as? String ?? "Owner",
                           ownerDevice: device.lowercased(), ownerDeviceName: env.fields["ownerDeviceName"] as? String ?? "",
                           key: key, created: (env.fields["created"] as? Double) ?? 0)
    }

    func encoded(signedWith key: P256.Signing.PrivateKey) -> String? {
        let fields: [String: Any] = ["app": "TimeCraft", "team": 1, "id": teamID.uuidString.lowercased(), "name": name,
                                     "owner": ownerID.uuidString.lowercased(), "ownerName": ownerName,
                                     "ownerDevice": ownerDevice, "ownerDeviceName": ownerDeviceName,
                                     "key": self.key, "created": created]
        return TeamCrypto.payload(fields).flatMap { TeamCrypto.envelope($0, key: key) }
    }
}

/// One verified change line: the signature matched the key in its file's header.
struct TeamLine {
    var device: String      // the file's device id
    var key: String         // the file's header key
    var seq: Int            // line number in the file, for a stable order
    var member: UUID?
    var kind: String
    var id: String
    var t: Double
    var del: Bool
    var rec: Data?

    init?(fields f: [String: Any], device: String, key: String, seq: Int) {
        guard let k = f["k"] as? String, let id = f["id"] as? String,
              let t = (f["t"] as? NSNumber)?.doubleValue, let d = f["d"] as? String, d.lowercased() == device else { return nil }
        self.device = device
        self.key = key
        self.seq = seq
        member = (f["m"] as? String).flatMap(UUID.init(uuidString:))
        kind = k
        self.id = id.lowercased()
        self.t = t
        del = f["del"] as? Bool ?? false
        if !del {
            guard let rec = f["rec"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: rec, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
            self.rec = data
        }
    }

    var key2: String { kind + ":" + id }
}

struct TeamRejection: Hashable, Identifiable {
    var id: String { device + "#" + String(seq) }
    var device: String
    var seq: Int
    var kind: String
    var reason: String
}

/// Everything the team folder says, after checking each line's signer and permission.
struct TeamState {
    var genesis: TeamGenesis
    var settings: TeamSettings
    var members: [UUID: TeamMember] = [:]
    var devices: [String: TeamDevice] = [:]
    var roles: [UUID: TeamRole] = [:]
    var clients: [UUID: Client] = [:]
    var projects: [UUID: Project] = [:]
    var tasks: [UUID: TaskItem] = [:]
    var assigns: [String: TeamAssign] = [:]
    /// Keyed by "<entry id>@<member id>": each person writes only in their own namespace,
    /// so nobody can take over or delete another person's entry, even with a forged clock.
    var entries: [String: TimeEntry] = [:]
    var sharedWork: [UUID: TeamSharedWork] = [:]
    /// Newest accepted change per "kind:id": (time, device).
    var stamps: [String: (t: Double, d: String)] = [:]
    var rejected: [TeamRejection] = []
    /// Accepted levels, assignments and settings in time order: what someone was allowed to do when they
    /// signed a line. Taking access away stops new work but keeps what was done before.
    var levelHistory: [UUID: [(t: Double, level: TeamLevel)]] = [:]
    var assignHistory: [String: [(t: Double, access: ProjectAccess?)]] = [:]
    var settingsHistory: [(t: Double, contributorsAddTasks: Bool, lockDays: Int)] = []

    init(genesis: TeamGenesis) {
        self.genesis = genesis
        settings = TeamSettings(name: genesis.name)
        var owner = TeamMember(id: genesis.ownerID, name: genesis.ownerName, level: .owner)
        owner.colorHex = "#0E9F9A"
        members[owner.id] = owner
        devices[genesis.ownerDevice] = TeamDevice(id: genesis.ownerDevice, memberID: owner.id, key: genesis.key, name: genesis.ownerDeviceName)
    }

    func level(_ m: UUID?) -> TeamLevel? { m.flatMap { members[$0]?.level } }
    func isAdmin(_ m: UUID?) -> Bool { level(m)?.isAdmin ?? false }

    func access(_ m: UUID?, project: UUID?) -> ProjectAccess? {
        guard let m, let project, projects[project] != nil else { return nil }
        if isAdmin(m) { return .manager }
        let a = assigns[TeamAssign.key(project, m)]?.access
        if level(m) == .viewer, a != nil { return .viewer }
        return a
    }

    /// Access at time t, from the accepted history (nil before anything was granted).
    func access(_ m: UUID?, project: UUID?, at t: Double) -> ProjectAccess? {
        guard let m, let project, projects[project] != nil else { return nil }
        let level: TeamLevel? = m == genesis.ownerID ? .owner : levelHistory[m]?.last(where: { $0.t <= t })?.level
        if level?.isAdmin == true { return .manager }
        let a = assignHistory[TeamAssign.key(project, m)]?.last(where: { $0.t <= t })?.access
        if level == .viewer, a != nil { return .viewer }
        return a
    }

    /// May log time on the project: now, or when the line was signed (so history stays when access is taken away).
    func canLog(_ m: UUID, project p: UUID, at t: Double) -> Bool {
        access(m, project: p)?.canLog == true || access(m, project: p, at: t)?.canLog == true
    }

    func isManager(_ m: UUID, project p: UUID?, at t: Double) -> Bool {
        access(m, project: p) == .manager || access(m, project: p, at: t) == .manager
    }

    func contributorsAddTasks(at t: Double) -> Bool {
        settingsHistory.last(where: { $0.t <= t })?.contributorsAddTasks ?? false
    }

    /// The lock in force when a line was signed: turning a lock on later keeps what was accepted before
    /// and only stops later changes.
    func lockDays(at t: Double) -> Int {
        settingsHistory.last(where: { $0.t <= t })?.lockDays ?? 0
    }

    func isLocked(start: Date, at t: Double) -> Bool {
        let days = lockDays(at: t)
        return days > 0 && start.timeIntervalSince1970 < t - Double(days) * 86400
    }

    /// Fills the histories from the governance lines that were accepted, sorted by (t, device, line).
    mutating func recordHistory(_ accepted: [TeamLine]) {
        for l in accepted {
            switch l.kind {
            case "member":
                guard !l.del, let id = UUID(uuidString: l.id), let rec = l.rec, let m = try? TeamFold.decoder.decode(TeamMember.self, from: rec) else { continue }
                levelHistory[id, default: []].append((l.t, m.level))
            case "assign":
                if l.del { assignHistory[l.id, default: []].append((l.t, nil)); continue }
                guard let rec = l.rec, let a = try? TeamFold.decoder.decode(TeamAssign.self, from: rec) else { continue }
                assignHistory[l.id, default: []].append((l.t, a.access))
            case "team":
                guard !l.del, let rec = l.rec, let v = try? TeamFold.decoder.decode(TeamSettings.self, from: rec) else { continue }
                settingsHistory.append((l.t, v.contributorsAddTasks, v.lockDays))
            default: continue
            }
        }
    }

    /// The member whose device signed a line, if that device and member were valid at time t.
    func signer(_ l: TeamLine) -> UUID? {
        guard let dev = devices[l.device], dev.key == l.key, let m = dev.memberID, let member = members[m] else { return nil }
        if let r = dev.revokedAt, l.t >= r.timeIntervalSince1970 { return nil }
        if let r = member.removedAt, l.t >= r.timeIntervalSince1970 { return nil }
        if let claimed = l.member, claimed != m { return nil }
        return m
    }

    static func entryKey(_ id: UUID, _ m: UUID) -> String { id.uuidString.lowercased() + "@" + m.uuidString.lowercased() }

    func project(ofTask t: UUID?) -> UUID? { t.flatMap { tasks[$0]?.projectID } }

    func roleRate(_ e: TimeEntry) -> Double? { e.roleID.flatMap { roles[$0]?.hourlyRate } }

    /// Entries this member may see in the team views.
    func visibleEntries(for m: UUID?) -> [TimeEntry] {
        entries.values.filter { e in
            if e.memberID == m { return true }
            guard let p = project(ofTask: e.taskID), let a = access(m, project: p) else { return false }
            return a != .contributor || settings.membersSeeAll
        }
    }
}

enum TeamFold {
    static let governance: Set<String> = ["team", "member", "device", "role", "client", "project", "assign"]
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static func ordered(_ a: TeamLine, _ b: TeamLine) -> Bool {
        if a.t != b.t { return a.t < b.t }
        if a.device != b.device { return a.device < b.device }
        return a.seq < b.seq
    }

    /// Builds the team state from every verified line. Deterministic for the same set of lines.
    static func fold(genesis: TeamGenesis, lines: [TeamLine]) -> TeamState {
        var s = TeamState(genesis: genesis)
        let sorted = lines.sorted(by: ordered)
        var pending = sorted.filter { governance.contains($0.kind) }
        // Governance lines may be signed by people whose own approval arrives later in time
        // (clocks differ): keep passing over the rest until nothing more is accepted.
        var progress = true
        var accepted: [TeamLine] = []
        while progress && !pending.isEmpty {
            progress = false
            var rest: [TeamLine] = []
            for l in pending {
                switch authorizeGovernance(l, &s) {
                case .accepted: progress = true; accepted.append(l)
                case .notYet: rest.append(l)
                }
            }
            pending = rest
        }
        s.recordHistory(accepted.sorted(by: ordered))
        for l in pending {
            s.rejected.append(TeamRejection(device: l.device, seq: l.seq, kind: l.kind, reason: governanceReason(l, s)))
        }
        // Tasks, then entries, each in time order.
        for l in sorted where l.kind == "task" { if let r = applyTask(l, &s) { s.rejected.append(r) } }
        for l in sorted where l.kind == "shared" { if let r = applySharedWork(l, &s) { s.rejected.append(r) } }
        for l in sorted where l.kind == "entry" { if let r = applyEntry(l, &s) { s.rejected.append(r) } }
        for l in sorted where !governance.contains(l.kind) && l.kind != "task" && l.kind != "entry" && l.kind != "shared" {
            s.rejected.append(TeamRejection(device: l.device, seq: l.seq, kind: l.kind, reason: "Unknown record kind"))
        }
        return s
    }

    private enum Outcome { case accepted, notYet }

    private static func newer(_ l: TeamLine, _ s: TeamState) -> Bool {
        guard let cur = s.stamps[l.key2] else { return true }
        return l.t != cur.t ? l.t > cur.t : l.device > cur.d
    }

    private static func governanceReason(_ l: TeamLine, _ s: TeamState) -> String {
        s.signer(l) == nil ? "Signed by a device that is not approved" : "Not allowed for this person"
    }

    private static func authorizeGovernance(_ l: TeamLine, _ s: inout TeamState) -> Outcome {
        guard let m = s.signer(l) else { return .notYet }
        let admin = s.isAdmin(m)
        let owner = s.level(m) == .owner
        switch l.kind {
        case "team":
            guard admin, l.id == s.genesis.teamID.uuidString.lowercased() else { return .notYet }
            if l.del { return .notYet }
            guard let rec = l.rec, let v = try? decoder.decode(TeamSettings.self, from: rec) else { return .notYet }
            if newer(l, s) { s.settings = v; s.stamps[l.key2] = (l.t, l.device) }
            return .accepted
        case "member":
            guard !l.del, let rec = l.rec, var v = try? decoder.decode(TeamMember.self, from: rec),
                  v.id.uuidString.lowercased() == l.id else { return .notYet }
            let current = s.members[v.id]
            // "Removed" is stored as a removal time; the level stays, so what they did before still counts.
            if v.level == .removed {
                v.level = current?.level ?? .member
                if v.removedAt == nil { v.removedAt = Date(timeIntervalSince1970: l.t) }
            }
            if v.id == s.genesis.ownerID { v.level = .owner; v.removedAt = nil }   // nobody changes the owner
            if !admin {
                // People may edit their own name, colour and live sharing only.
                guard v.id == m, let current, v.level == current.level, v.removedAt == current.removedAt else { return .notYet }
            } else if !owner {
                // Admins cannot create, change or remove admins (or themselves into one).
                if v.level == .admin || current?.level == .admin || current?.level == .owner {
                    guard v.id == m, let current, v.level == current.level else { return .notYet }
                }
            }
            if newer(l, s) { s.members[v.id] = v; s.stamps[l.key2] = (l.t, l.device) }
            return .accepted
        case "device":
            guard !l.del, let rec = l.rec, let v = try? decoder.decode(TeamDevice.self, from: rec), v.id == l.id else { return .notYet }
            let current = s.devices[v.id]
            if v.id == s.genesis.ownerDevice && v.key != s.genesis.key { return .notYet }
            if let current, current.key != v.key { return .notYet }   // a device id keeps its key for good
            let ownerTarget = (v.memberID ?? current?.memberID) == s.genesis.ownerID
            if admin {
                if ownerTarget && !owner { return .notYet }
            } else {
                // A member approves or revokes devices for themselves; a new one must have agreed to it.
                guard v.memberID == m, current?.memberID == nil || current?.memberID == m else { return .notYet }
                if current == nil {
                    guard let proof = v.proof,
                          TeamCrypto.verify(TeamDevice.proofText(team: s.genesis.teamID, member: m, device: v.id), signature: proof, key: v.key) else { return .notYet }
                }
            }
            if newer(l, s) { s.devices[v.id] = v; s.stamps[l.key2] = (l.t, l.device) }
            return .accepted
        case "role":
            guard admin else { return .notYet }
            return apply(l, &s, \.roles, TeamRole.self)
        case "client":
            guard admin else { return .notYet }
            return apply(l, &s, \.clients, Client.self, team: true)
        case "project":
            guard admin else { return .notYet }
            return apply(l, &s, \.projects, Project.self, team: true)
        case "assign":
            let parts = l.id.split(separator: "_").map(String.init)
            guard parts.count == 2, let p = UUID(uuidString: parts[0]), let target = UUID(uuidString: parts[1]) else { return .notYet }
            let mine = s.access(m, project: p)
            if !admin {
                // Managers add and change contributors and viewers on their own project.
                guard mine == .manager, s.projects[p] != nil, !s.isAdmin(target) else { return .notYet }
                if let cur = s.assigns[l.id], cur.access == .manager, target != m { return .notYet }
            }
            if l.del {
                if newer(l, s) { s.assigns.removeValue(forKey: l.id); s.stamps[l.key2] = (l.t, l.device) }
                return .accepted
            }
            guard let rec = l.rec, let v = try? decoder.decode(TeamAssign.self, from: rec),
                  v.projectID == p, v.memberID == target else { return .notYet }
            if !admin && v.access == .manager && target != m { return .notYet }
            if newer(l, s) { s.assigns[l.id] = v; s.stamps[l.key2] = (l.t, l.device) }
            return .accepted
        default:
            return .notYet
        }
    }

    private static func apply<T: Decodable & Identifiable>(_ l: TeamLine, _ s: inout TeamState,
                                                          _ path: WritableKeyPath<TeamState, [UUID: T]>, _ type: T.Type,
                                                          team: Bool = false) -> Outcome where T.ID == UUID {
        guard let uuid = UUID(uuidString: l.id) else { return .notYet }
        if l.del {
            if newer(l, s) { s[keyPath: path].removeValue(forKey: uuid); s.stamps[l.key2] = (l.t, l.device) }
            return .accepted
        }
        guard let rec = l.rec, var v = try? decoder.decode(T.self, from: rec), v.id == uuid else { return .notYet }
        if team {
            if var c = v as? Client { c.teamID = s.genesis.teamID; v = c as! T }
            if var p = v as? Project { p.teamID = s.genesis.teamID; v = p as! T }
        }
        if newer(l, s) { s[keyPath: path][uuid] = v; s.stamps[l.key2] = (l.t, l.device) }
        return .accepted
    }

    private static func reject(_ l: TeamLine, _ reason: String) -> TeamRejection {
        TeamRejection(device: l.device, seq: l.seq, kind: l.kind, reason: reason)
    }

    private static func applyTask(_ l: TeamLine, _ s: inout TeamState) -> TeamRejection? {
        guard let m = s.signer(l) else { return reject(l, "Signed by a device that is not approved") }
        guard let uuid = UUID(uuidString: l.id) else { return reject(l, "Bad id") }
        let current = s.tasks[uuid]
        if l.del {
            guard s.isManager(m, project: current?.projectID, at: l.t) || current == nil && s.isAdmin(m) else { return reject(l, "Only managers delete tasks") }
            if newer(l, s) { s.tasks.removeValue(forKey: uuid); s.stamps[l.key2] = (l.t, l.device) }
            return nil
        }
        guard let rec = l.rec, let v = try? decoder.decode(TaskItem.self, from: rec), v.id == uuid else { return reject(l, "Unreadable task") }
        // With the team's setting on, contributors may add tasks; changing them stays with managers.
        // Judged now or when it was signed, so turning the setting off later keeps the tasks added before.
        let adding = current == nil
            && (s.settings.contributorsAddTasks && s.access(m, project: v.projectID)?.canLog == true
                || s.contributorsAddTasks(at: l.t) && s.access(m, project: v.projectID, at: l.t)?.canLog == true)
        guard s.isManager(m, project: v.projectID, at: l.t) || adding else { return reject(l, "Only managers change tasks") }
        if let current, current.projectID != v.projectID, !s.isManager(m, project: current.projectID, at: l.t) {
            return reject(l, "Only managers of both projects move tasks")
        }
        if newer(l, s) { s.tasks[uuid] = v; s.stamps[l.key2] = (l.t, l.device) }
        return nil
    }

    private static func applySharedWork(_ l: TeamLine, _ s: inout TeamState) -> TeamRejection? {
        guard let m = s.signer(l) else { return reject(l, "Signed by a device that is not approved") }
        guard let uuid = UUID(uuidString: l.id) else { return reject(l, "Bad id") }
        let current = s.sharedWork[uuid]
        if let current, current.organizer != m, !s.isAdmin(m) { return reject(l, "Only the person who logged it changes shared work") }
        if l.del {
            if newer(l, s) { s.sharedWork.removeValue(forKey: uuid); s.stamps[l.key2] = (l.t, l.device) }
            return nil
        }
        guard let rec = l.rec, let v = try? decoder.decode(TeamSharedWork.self, from: rec), v.id == uuid else { return reject(l, "Unreadable shared work") }
        guard v.organizer == (current?.organizer ?? m) else { return reject(l, "Shared work names another organizer") }
        guard v.end > v.start else { return reject(l, "Shared work has no length") }
        guard let p = s.project(ofTask: v.taskID), s.canLog(m, project: p, at: l.t) else { return reject(l, "Not a contributor on this project") }
        // Logging only for others (without yourself) is for managers.
        guard v.attendees.contains(v.organizer) || s.isManager(m, project: p, at: l.t) else { return reject(l, "Only managers log shared work without taking part") }
        if s.isLocked(start: v.start, at: l.t) { return reject(l, "Shared work is locked") }
        if newer(l, s) { s.sharedWork[uuid] = v; s.stamps[l.key2] = (l.t, l.device) }
        return nil
    }

    private static func applyEntry(_ l: TeamLine, _ s: inout TeamState) -> TeamRejection? {
        guard let m = s.signer(l) else { return reject(l, "Signed by a device that is not approved") }
        guard let uuid = UUID(uuidString: l.id) else { return reject(l, "Bad id") }
        let slot = TeamState.entryKey(uuid, m)
        let stampKey = "entry:" + slot
        let current = s.entries[slot]
        func newerHere() -> Bool {
            guard let cur = s.stamps[stampKey] else { return true }
            return l.t != cur.t ? l.t > cur.t : l.device > cur.d
        }
        func locked(_ e: TimeEntry) -> Bool {
            s.isLocked(start: e.start, at: l.t)
        }
        // An attendee's first copy of accepted shared work is judged by the lock when the shared work was
        // accepted, so someone who syncs after a lock was turned on still gets their time. Later edits are not.
        func fromSharedWork(_ e: TimeEntry) -> Bool {
            guard current == nil, let w = s.sharedWork.values.first(where: { TeamSharedWork.entryID(work: $0.id, member: m) == uuid }),
                  w.attendees.contains(m), w.taskID == e.taskID, w.start == e.start, w.end == e.end,
                  let accepted = s.stamps["shared:" + w.id.uuidString.lowercased()] else { return false }
            return !s.isLocked(start: e.start, at: accepted.t)
        }
        if l.del {
            if let current, locked(current) { return reject(l, "Entry is locked") }
            if newerHere() { s.entries.removeValue(forKey: slot); s.stamps[stampKey] = (l.t, l.device) }
            return nil
        }
        guard let rec = l.rec, var v = try? decoder.decode(TimeEntry.self, from: rec), v.id == uuid else { return reject(l, "Unreadable entry") }
        guard v.memberID == m else { return reject(l, "Entry names another person") }
        guard let p = s.project(ofTask: v.taskID) else { return reject(l, "Unknown task") }
        guard s.canLog(m, project: p, at: l.t) else { return reject(l, "Not a contributor on this project") }
        if (locked(v) && !fromSharedWork(v)) || (current.map(locked) ?? false) { return reject(l, "Entry is locked") }
        v.diary = ""
        v.rating = nil
        if newerHere() { s.entries[slot] = v; s.stamps[stampKey] = (l.t, l.device) }
        return nil
    }
}

extension ProjectAccess: Comparable {
    private var rank: Int { self == .viewer ? 0 : self == .contributor ? 1 : 2 }
    static func < (a: ProjectAccess, b: ProjectAccess) -> Bool { a.rank < b.rank }
}
