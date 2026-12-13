import SwiftUI
import CryptoKit
import Security
import Combine

/// Encrypted attachment sync through the sync folder.
///
/// Each attached document is sealed with AES-256-GCM under a key derived from a passphrase you
/// choose (PBKDF2-SHA256, 600,000 rounds) and stored as
///     <sync folder>/Encrypted Attachments/<session UUID>/<opaque name>.tcf
/// The file name is a keyed hash, so neither names nor contents are readable in the cloud.
/// Every Mac uses the same passphrase; each keeps it in its own Keychain.
/// Edits and removals sync; see "MARK: Files" for the rules that keep documents safe.
final class AttachmentSync: ObservableObject {
    static let shared = AttachmentSync()

    static let folderName = "Encrypted Attachments"
    static let keyFileName = "attachments-key.json"
    private static let keychainService = "TimeCraft attachment sync"
    private static let magic = Data("TCF1".utf8)

    @Published private(set) var isRunning = false
    @Published private(set) var status = ""
    @Published private(set) var hasKey = false
    @AppStorage("attachmentSyncAuto") var automatic = true

    private var key: SymmetricKey?
    /// The sync folder the loaded key belongs to.
    private var keyFolder: String?
    private var folderWatch: AnyCancellable?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "local.timecraft.attachment-sync", qos: .utility)

    struct KeyFile: Codable {
        let version: Int
        let salt: Data
        let check: Data     // "TimeCraft" sealed with the key, to verify a passphrase
    }

    struct SyncError: LocalizedError { let errorDescription: String? }

    // MARK: Key

    private var keyFileURL: URL? { SyncEngine.shared.folderURL?.appendingPathComponent(Self.folderName).appendingPathComponent(Self.keyFileName) }

    /// True when another Mac already chose a passphrase for this sync folder.
    var folderHasPassphrase: Bool { keyFileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    func start() {
        loadKeyFromKeychain()
        // A different sync folder has its own passphrase: reload the key whenever the folder changes.
        folderWatch = SyncEngine.shared.$folderURL.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshForCurrentFolder() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            guard let self, self.automatic else { return }
            self.syncNow()
        }
        timer?.tolerance = 60
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            if self?.automatic == true { self?.syncNow() }
        }
    }

    private func keychainAccount() -> String { SyncEngine.shared.folderURL?.path ?? "default" }

    /// Reloads the key when the sync folder changed since it was loaded.
    func refreshForCurrentFolder() {
        if keyFolder != SyncEngine.shared.folderURL?.path { loadKeyFromKeychain() }
    }

    /// True when the key opens the check value in the sync folder's key file.
    func keyMatchesFolder(_ k: SymmetricKey) -> Bool { keyCheck(k) == true }

    /// true or false when the folder's key file could be read, nil when it could not.
    private func keyCheck(_ k: SymmetricKey) -> Bool? {
        guard let url = keyFileURL, let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(KeyFile.self, from: data),
              let box = try? AES.GCM.SealedBox(combined: file.check) else { return nil }
        return (try? AES.GCM.open(box, using: k)) == Data("TimeCraft".utf8)
    }

    private func loadKeyFromKeychain() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: Self.keychainService,
                                kSecAttrAccount as String: keychainAccount(),
                                kSecReturnData as String: true]
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data, data.count == 32 {
            key = SymmetricKey(data: data)
        } else {
            key = nil
        }
        // A saved key that the folder's key file rejects (the folder was set up again) is not used.
        if let k = key, keyCheck(k) == false { key = nil }
        keyFolder = SyncEngine.shared.folderURL?.path
        hasKey = key != nil
    }

    private func saveKeyToKeychain(_ k: SymmetricKey) throws {
        let raw = k.withUnsafeBytes { Data($0) }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: Self.keychainService,
                                   kSecAttrAccount as String: keychainAccount()]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = raw
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            let why = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            throw SyncError(errorDescription: "The passphrase could not be saved in the Keychain (\(why)).")
        }
    }

    func forgetKey() {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: Self.keychainService,
                                   kSecAttrAccount as String: keychainAccount()]
        SecItemDelete(base as CFDictionary)
        key = nil
        hasKey = false
        status = "Passphrase removed from this Mac."
    }

    /// First Mac: creates the key file. Other Macs: checks the passphrase against it.
    func usePassphrase(_ passphrase: String) throws {
        guard let url = keyFileURL else { throw SyncError(errorDescription: "Choose a sync folder first.") }
        let fm = FileManager.default
        let k: SymmetricKey
        if fm.fileExists(atPath: url.path) {
            let file = try JSONDecoder().decode(KeyFile.self, from: Data(contentsOf: url))
            k = try Vault.key(passphrase, file.salt)
            let box = try AES.GCM.SealedBox(combined: file.check)
            guard (try? AES.GCM.open(box, using: k)) == Data("TimeCraft".utf8) else {
                throw SyncError(errorDescription: "That passphrase does not match the one used on your other Mac.")
            }
        } else {
            guard passphrase.count >= 12 else { throw SyncError(errorDescription: "Use at least 12 characters.") }
            let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
            k = try Vault.key(passphrase, salt)
            guard let check = try AES.GCM.seal(Data("TimeCraft".utf8), using: k).combined else {
                throw SyncError(errorDescription: "Could not create the key.")
            }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(KeyFile(version: 1, salt: salt, check: check)).write(to: url, options: .withoutOverwriting)
        }
        try saveKeyToKeychain(k)
        key = k
        keyFolder = SyncEngine.shared.folderURL?.path
        hasKey = true
        status = "Passphrase saved in this Mac's Keychain."
    }

    // MARK: Files
    //
    // Each document is kept in the sync folder as a series of encrypted versions:
    //     <name tag>-<milliseconds>-<revision>-<parent>.tcf
    // The name tag is a keyed hash of the session and file name. The revision is a random id, new
    // for every change ("r…"), or "x…" for a removal; it never repeats, even when content returns
    // to an earlier state. The parent is the revision this one replaces ("none" for the first).
    // A revision that no other revision names as its parent is a head; two heads mean two Macs
    // changed the document without seeing each other's change.
    //
    // Rules that keep documents safe:
    // - Only a removal made in TimeCraft (Move to Trash in a session's files) is sent as a removal.
    //   A document that is missing or unreadable on this Mac is never treated as removed: a missing
    //   one is restored from the sync folder, an unreadable one is left alone and reported.
    // - Every version is decrypted and checked (AES-GCM, session, file name) before it is used.
    //   A damaged or forged file is ignored and reported.
    // - Nothing is replaced or removed by a revision that is not newer than this Mac's: when the sync
    //   folder shows only older revisions, the document is kept and the sync reports it is waiting.
    // - A removal made here stays pending until it is written to the sync folder.
    // - Concurrent changes keep every version: the newest stays under the file's name, the others
    //   become "name (conflict xxxxxx).ext", named the same on every Mac.
    // - A document removed on another Mac goes to this Mac's Trash. Older versions stay in the
    //   sync folder. This Mac remembers the removal, so an older version that shows up again later
    //   (a cloud service still downloading, or a file hidden for a while) never brings it back.
    // - History survives missing or late files (0.9.11): every version carries its history, and each
    //   Mac keeps what it learned. Versions are compared by that history, not by which files happen to
    //   be present. Two heads whose history has a gap are not merged until the gap is filled (or this
    //   Mac has seen it for three days; then the newest wins, and an older version is never brought
    //   back over a newer removal), so a late file never turns a plain edit into a conflict.
    // - A copy synced before and unchanged since is never sent again while the sync folder shows none
    //   of the document's history (0.9.12): the folder may still be downloading a removal.
    // Each Mac remembers the version it last synced (attachment-sync-state.json next to data.json)
    // and the removals made in TimeCraft not yet sent there.

    static func opaqueName(_ entryID: UUID, _ fileName: String, key: SymmetricKey) -> String {
        tag(entryID.uuidString + "/" + fileName, key: key)
    }

    static func versionTag(_ entryID: UUID, _ fileName: String, content: Data, key: SymmetricKey) -> String {
        tag("v1|" + entryID.uuidString + "/" + fileName + "|" + SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined(), key: key)
    }

    private static func tag(_ text: String, key: SymmetricKey) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)
        return Data(mac).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func removalTag() -> String { "x" + randomHex(31) }

    /// A new revision id: unique for every change, even when the content repeats an earlier one.
    static func newRevision() -> String { "r" + randomHex(31) }

    private static func randomHex(_ n: Int) -> String {
        (0..<n).map { _ in String("0123456789abcdef".randomElement()!) }.joined()
    }

    /// What an encrypted version holds. `edges` (0.9.11) lists the version's history as
    /// [revision, parent] pairs, nearest first, so a Mac can tell what a version replaces even when
    /// the files in between have not reached its sync folder yet. Older versions have none.
    struct Sealed: Codable {
        let name: String
        let bytes: Data
        var deleted: Bool? = nil
        var edges: [[String]]? = nil
    }

    /// How many history pairs a version carries (the nearest ones).
    static let historyLimit = 400
    /// How long a gap in a document's history may hold back merging versions, in milliseconds.
    static let gapPatience: Int64 = 3 * 24 * 3600 * 1000

    static func seal(_ sealed: Sealed, entryID: UUID, key: SymmetricKey) throws -> Data {
        let payload = try PropertyListEncoder().encode(sealed)
        guard let box = try AES.GCM.seal(payload, using: key, authenticating: magic + Data(entryID.uuidString.utf8)).combined else {
            throw SyncError(errorDescription: "Could not encrypt \(sealed.name).")
        }
        return magic + box
    }

    static func open(_ data: Data, entryID: UUID, key: SymmetricKey) throws -> Sealed {
        guard data.prefix(4) == magic else { throw SyncError(errorDescription: "Not a TimeCraft attachment.") }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(4))
        let plain = try AES.GCM.open(box, using: key, authenticating: magic + Data(entryID.uuidString.utf8))
        return try PropertyListDecoder().decode(Sealed.self, from: plain)
    }

    /// What this Mac last synced with one sync folder and key: per "<session UUID>/<file name>",
    /// the version tag; and removals made in TimeCraft not yet sent there. A different folder or
    /// key starts a fresh state, so a removal never carries over to another sync folder.
    struct State: Codable {
        var remote: String
        var keyID: String
        var files: [String: String] = [:]
        /// Content tag of each file as last synced (the revision says which event, this says what).
        var hashes: [String: String] = [:]
        var pendingRemovals: [String] = []
        /// Revision -> the revisions it replaces, learned from verified versions. It keeps a document's
        /// history known when files are missing from the sync folder or arrive out of order.
        var parents: [String: [String]] = [:]
        /// When this Mac first saw a gap in a document's history (milliseconds), per "<session UUID>/<file name>".
        var gapSince: [String: Int64] = [:]

        init(remote: String, keyID: String) { self.remote = remote; self.keyID = keyID }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            remote = try c.decode(String.self, forKey: .remote)
            keyID = try c.decode(String.self, forKey: .keyID)
            files = try c.decodeIfPresent([String: String].self, forKey: .files) ?? [:]
            hashes = try c.decodeIfPresent([String: String].self, forKey: .hashes) ?? [:]
            pendingRemovals = try c.decodeIfPresent([String].self, forKey: .pendingRemovals) ?? []
            parents = try c.decodeIfPresent([String: [String]].self, forKey: .parents) ?? [:]
            gapSince = try c.decodeIfPresent([String: Int64].self, forKey: .gapSince) ?? [:]
        }
    }

    static func keyID(_ key: SymmetricKey) -> String { tag("key-id", key: key) }

    /// The state for this sync folder and key, or a fresh one.
    static func loadState(local: URL, remote: URL, key: SymmetricKey) -> State {
        let path = remote.standardizedFileURL.path, id = keyID(key)
        return (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL(local))))
            .flatMap { $0.remote == path && $0.keyID == id ? $0 : nil }
            ?? State(remote: path, keyID: id)
    }

    /// Writes a new sync-folder file whole, never replacing one already there.
    /// (Foundation does not allow .atomic together with .withoutOverwriting.)
    static func writeNew(_ data: Data, to target: URL) throws {
        let tmp = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        try data.write(to: tmp)
        do { try FileManager.default.moveItem(at: tmp, to: target) }
        catch { try? FileManager.default.removeItem(at: tmp); throw error }
    }

    static func stateURL(_ local: URL) -> URL { local.appendingPathComponent("attachment-sync-state.json") }
    static func pendingRemovals(local: URL, remote: URL, key: SymmetricKey) -> Set<String> {
        Set(loadState(local: local, remote: remote, key: key).pendingRemovals)
    }

    /// Records that the person removed a document in TimeCraft, so the next sync with this
    /// sync folder and key removes it on the other Macs.
    static func recordRemoval(local: URL, remote: URL, key: SymmetricKey, entryID: UUID, name: String) throws {
        var state = loadState(local: local, remote: remote, key: key)
        let k = entryID.uuidString + "/" + name
        guard let m = state.files[k], !isRemovalRevision(m), !state.pendingRemovals.contains(k) else { return }   // never synced here: nothing to remove elsewhere
        state.pendingRemovals.append(k)
        try JSONEncoder().encode(state).write(to: stateURL(local), options: .atomic)
    }

    /// Called by the session files window after Move to Trash.
    func noteRemoval(entryID: UUID, name: String, local: URL) {
        refreshForCurrentFolder()
        guard let k = key, let remote = SyncEngine.shared.folderURL else { return }   // not syncing attachments
        queue.async {
            do { try Self.recordRemoval(local: local, remote: remote, key: k, entryID: entryID, name: name) }
            catch { DispatchQueue.main.async { self.status = "Could not record the removal of \(name): \(error.localizedDescription)" } }
        }
    }

    static func isRemovalRevision(_ r: String) -> Bool { r.hasPrefix("x") || r == "deleted" }

    struct Version {
        let url: URL
        let millis: Int64
        let tag: String          // revision: "r…" (0.9.7–0.9.8: the content tag), or "x…" for a removal
        let parent: String       // revision this one replaces, or "none"
        var isRemoval: Bool { AttachmentSync.isRemovalRevision(tag) }
    }

    struct Result {
        var sent = 0, received = 0, removed = 0, restored = 0, conflicts = 0, waiting = 0
        var problems: [String] = []
        var summary: String {
            var parts = ["sent \(sent)", "received \(received)"]
            if removed > 0 { parts.append("removed \(removed)") }
            if restored > 0 { parts.append("restored \(restored) missing") }
            if conflicts > 0 { parts.append("\(conflicts) kept as conflict copies") }
            if waiting > 0 { parts.append("\(waiting) waiting for the sync folder") }
            return parts.joined(separator: ", ")
        }
    }

    /// How a document removed on another Mac leaves this one: to the Trash, so it can be put back.
    static var removeFile: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    /// "Notes.md" + tag -> "Notes (conflict 3fa2c1).md": the same on every Mac.
    static func conflictName(_ name: String, tag: String) -> String {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        return base + " (conflict \(tag.prefix(6)))" + (ext.isEmpty ? "" : "." + ext)
    }

    /// One pass both ways.
    static func exchange(entries: [UUID], local: URL, remote: URL, key: SymmetricKey, now: Date = Date()) -> Result {
        let fm = FileManager.default
        var result = Result()
        var state = loadState(local: local, remote: remote, key: key)
        let pending = Set(state.pendingRemovals)
        var handled = Set<String>()           // pending removals that are done
        var stamp = Int64(now.timeIntervalSince1970 * 1000)

        for id in entries {
            let remoteDir = remote.appendingPathComponent(folderName).appendingPathComponent(id.uuidString)
            let prefix = id.uuidString + "/"
            let dir = SessionFiles.directory(local, id)

            // This Mac's documents: readable ones with their tags, and unreadable ones to leave alone.
            let localFiles: [URL]
            do { localFiles = try SessionFiles.list(local, id).filter { !$0.hasDirectoryPath } }
            catch { result.problems.append("Session files could not be read (\(error.localizedDescription))."); continue }
            var localData = [String: Data](), localVer = [String: String](), unreadable = Set<String>()
            for f in localFiles {
                let name = f.lastPathComponent
                if let data = try? Data(contentsOf: f) {
                    localData[name] = data
                    localVer[name] = versionTag(id, name, content: data, key: key)
                } else {
                    unreadable.insert(name)
                    result.problems.append("\(name) could not be read on this Mac, so it was left as it is.")
                }
            }

            // The sync folder's versions, grouped by name tag.
            var groups = [String: [Version]]()
            if let items = try? fm.contentsOfDirectory(at: remoteDir, includingPropertiesForKeys: nil) {
                for u in items where u.pathExtension == "tcf" {
                    let parts = u.deletingPathExtension().lastPathComponent.split(separator: "-").map(String.init)
                    guard parts.count == 3 || parts.count == 4, let ms = Int64(parts[1]) else { continue }
                    groups[parts[0], default: []].append(Version(url: u, millis: ms, tag: parts[2], parent: parts.count == 4 ? parts[3] : "none"))
                }
            }

            // Every file name this pass has to consider.
            var names = Set(localData.keys).union(unreadable)
            for k in state.files.keys where k.hasPrefix(prefix) { names.insert(String(k.dropFirst(prefix.count))) }
            for k in pending where k.hasPrefix(prefix) { names.insert(String(k.dropFirst(prefix.count))) }
            let known = Set(names.map { opaqueName(id, $0, key: key) })
            for (nameTag, versions) in groups where !known.contains(nameTag) {
                // A document new to this Mac: its name is inside any valid version.
                var found = false
                for v in versions.sorted(by: { $0.millis > $1.millis }) {
                    if let s = try? open(Data(contentsOf: v.url), entryID: id, key: key), opaqueName(id, s.name, key: key) == nameTag {
                        names.insert(s.name); found = true; break
                    }
                }
                if !found { result.problems.append("A file in the sync folder could not be opened (another passphrase, or damaged).") }
            }

            func valid(_ name: String) -> Bool {
                !name.hasPrefix(".") && !name.contains("/") && SessionFiles.extensions.contains((name as NSString).pathExtension.lowercased())
            }

            for name in names.sorted() where valid(name) && !unreadable.contains(name) {
                let k = prefix + name
                let nameTag = opaqueName(id, name, key: key)
                var versions = groups[nameTag] ?? []
                var checked = [String: Sealed]()   // revision -> verified content

                /// Decrypts and checks the newest file with this revision; nil when none passes.
                func verify(_ r: String) -> Sealed? {
                    if let s = checked[r] { return s }
                    for v in versions.filter({ $0.tag == r }).sorted(by: { $0.millis > $1.millis }) {
                        guard let s = try? open(Data(contentsOf: v.url), entryID: id, key: key), s.name == name else { continue }
                        if v.isRemoval ? s.deleted == true : s.deleted != true { checked[r] = s; return s }
                    }
                    return nil
                }
                func content(_ v: Version) -> String? {
                    guard !v.isRemoval, let s = verify(v.tag) else { return nil }
                    return versionTag(id, name, content: s.bytes, key: key)
                }
                /// What each revision replaces: the files in the sync folder, plus what this Mac learned from
                /// verified versions (theirs and earlier ones), so missing or late files do not break the history.
                func parentsOf(_ r: String) -> Set<String> {
                    var out = Set(state.parents[r] ?? [])
                    for v in versions where v.tag == r { out.insert(v.parent) }
                    return out
                }
                func learn(_ r: String, _ p: String) {
                    guard r != p, !(state.parents[r]?.contains(p) ?? false) else { return }
                    state.parents[r, default: []].append(p)
                }
                func learnSealed(_ s: Sealed, rev: String, parent: String) {
                    learn(rev, parent)
                    for e in s.edges ?? [] where e.count == 2 { learn(e[0], e[1]) }
                }
                /// Every revision `r` replaces, directly or not.
                func ancestors(_ r: String) -> Set<String> {
                    var seen = Set<String>(), todo = Array(parentsOf(r))
                    while let t = todo.popLast() {
                        guard t != "none", t != r, seen.insert(t).inserted else { continue }
                        todo.append(contentsOf: parentsOf(t))
                    }
                    return seen
                }
                /// True when `r`'s history reaches a revision this Mac knows nothing about yet.
                func hasGap(_ r: String) -> Bool {
                    ancestors(r).union([r]).contains { t in parentsOf(t).isEmpty && !versions.contains { $0.tag == t } }
                }
                /// The history a new version carries: [revision, parent] pairs, nearest first.
                func history(_ rev: String, _ parent: String) -> [[String]] {
                    var out = [[rev, parent]], seen = Set([rev]), queue = [rev, parent]
                    if parent != "none" { seen.insert(parent) }
                    var i = 0
                    while i < queue.count, out.count < historyLimit {
                        let t = queue[i]; i += 1
                        guard t != "none" else { continue }
                        for p in parentsOf(t).sorted() where p != "none" {
                            if !(t == rev && p == parent) { out.append([t, p]) }
                            if seen.insert(p).inserted { queue.append(p) }
                            if out.count >= historyLimit { break }
                        }
                    }
                    return out
                }
                /// Learns the history carried by versions whose parent this Mac has not seen, so a version
                /// that arrives before the ones in between is still placed correctly.
                func fillGaps() {
                    for v in versions where v.parent != "none" && parentsOf(v.parent).isEmpty && !versions.contains(where: { $0.tag == v.parent }) {
                        guard let s = try? open(Data(contentsOf: v.url), entryID: id, key: key), s.name == name,
                              v.isRemoval == (s.deleted == true) else { continue }
                        learnSealed(s, rev: v.tag, parent: v.parent)
                    }
                }
                /// Heads: valid revisions in the sync folder that no other revision replaces, newest first.
                func heads() -> [Version] {
                    while true {
                        var replaced = Set<String>()
                        for t in Set(versions.map(\.tag)) { replaced.formUnion(ancestors(t)) }
                        var newestByTag = [String: Version]()
                        for v in versions where !replaced.contains(v.tag) {
                            if let o = newestByTag[v.tag], o.millis >= v.millis { continue }
                            newestByTag[v.tag] = v
                        }
                        var hs = Array(newestByTag.values).sorted { ($0.millis, $0.tag) > ($1.millis, $1.tag) }
                        if hs.isEmpty, let newest = versions.max(by: { $0.millis < $1.millis }) { hs = [newest] }   // a loop: take the newest
                        if let bad = hs.first(where: { verify($0.tag) == nil }) {
                            result.problems.append("A damaged or unrecognised file for \(name) in the sync folder was ignored.")
                            versions.removeAll { $0.tag == bad.tag }
                            continue
                        }
                        // Verified heads: remember their history for when their files are hidden or gone.
                        for h in hs {
                            for v in versions where v.tag == h.tag { learn(v.tag, v.parent) }
                            if let s = verify(h.tag) { for e in s.edges ?? [] where e.count == 2 { learn(e[0], e[1]) } }
                        }
                        return hs
                    }
                }
                /// True when revision `r` was made after (replaces, directly or not) revision `base`.
                func descends(_ v: Version, from base: String) -> Bool { ancestors(v.tag).contains(base) }
                func upload(_ sealed: Sealed, rev: String, parent: String) throws {
                    try fm.createDirectory(at: remoteDir, withIntermediateDirectories: true)
                    stamp = max(stamp, versions.map(\.millis).max() ?? 0) + 1    // always newer than what is there
                    let target = remoteDir.appendingPathComponent("\(nameTag)-\(stamp)-\(rev)-\(parent).tcf")
                    var sealed = sealed
                    sealed.edges = history(rev, parent)
                    try writeNew(seal(sealed, entryID: id, key: key), to: target)
                    versions.append(Version(url: target, millis: stamp, tag: rev, parent: parent))
                    learnSealed(sealed, rev: rev, parent: parent)
                    if checked[rev] == nil { checked[rev] = sealed }
                }
                func writeLocal(_ bytes: Data, as fileName: String, replace: Bool) throws {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    let target = dir.appendingPathComponent(fileName)
                    if replace { try bytes.write(to: target, options: .atomic) }
                    else if !fm.fileExists(atPath: target.path) { try bytes.write(to: target, options: .withoutOverwriting) }
                }
                /// Saves another Mac's version as a conflict copy here and sends it at once,
                /// so every Mac gets it in its next sync. The name comes from the content, so it is the same on every Mac.
                func keepConflictCopy(_ bytes: Data) throws {
                    let copy = conflictName(name, tag: versionTag(id, name, content: bytes, key: key))
                    try writeLocal(bytes, as: copy, replace: false)
                    let copyKey = prefix + copy, copyTag = opaqueName(id, copy, key: key)
                    let hash = versionTag(id, copy, content: bytes, key: key)
                    if state.files[copyKey] == nil {
                        try fm.createDirectory(at: remoteDir, withIntermediateDirectories: true)
                        stamp += 1
                        let rev = newRevision()
                        let target = remoteDir.appendingPathComponent("\(copyTag)-\(stamp)-\(rev)-none.tcf")
                        try writeNew(seal(Sealed(name: copy, bytes: bytes), entryID: id, key: key), to: target)
                        groups[copyTag, default: []].append(Version(url: target, millis: stamp, tag: rev, parent: "none"))
                        state.files[copyKey] = rev
                        state.hashes[copyKey] = hash
                    }
                    result.conflicts += 1
                }
                func record(_ rev: String?, _ hash: String?) { state.files[k] = rev; state.hashes[k] = rev == nil ? nil : hash }
                func wait(_ why: String) {
                    result.waiting += 1
                    result.problems.append("\(name): \(why) Sync will try again.")
                }

                do {
                    fillGaps()
                    var hs = heads()
                    // Two heads can mean two Macs changed the document, or that the versions in between have
                    // not arrived yet. Wait while a head's history has a gap, unless it has stayed for days.
                    // The wait is timed from when this Mac first saw the gap, not from the age of the versions.
                    let gapped = hs.count > 1 && hs.contains { hasGap($0.tag) }
                    if gapped {
                        let since = state.gapSince[k] ?? stamp
                        state.gapSince[k] = since
                        if stamp - since < gapPatience {
                            wait("some earlier versions have not reached the sync folder yet, so nothing was merged.")
                            continue
                        }
                    } else {
                        state.gapSince[k] = nil
                    }
                    // Concurrent changes: keep every head, then record that they were merged. An edit wins over
                    // a removal it may not have seen. When the order cannot be proven (a gap that never filled),
                    // the newest version wins, and an older one is never brought back over a newer removal:
                    // it stays in the sync folder and is reported.
                    if hs.count > 1 {
                        let main = gapped ? hs[0] : (hs.first { !$0.isRemoval } ?? hs[0])
                        let mainContent = content(main)
                        for h in hs where h.tag != main.tag {
                            if !h.isRemoval, let s = verify(h.tag), content(h) != mainContent {
                                if main.isRemoval {
                                    result.problems.append("\(name): an older version whose place in the history is unknown was left in the sync folder, not restored.")
                                } else {
                                    try keepConflictCopy(s.bytes)
                                }
                            }
                            var merged = verify(main.tag)!
                            merged.edges = nil
                            try upload(merged, rev: main.tag, parent: h.tag)
                        }
                        hs = [main]
                    }
                    let R = hs.first
                    let L = localVer[name]
                    let M = state.files[k]
                    let MH = state.hashes[k] ?? M            // 0.9.7–0.9.8 states used the content tag as the revision
                    let changedHere = L != nil && (M == nil || L != MH)

                    if let L {
                        if pending.contains(k) { handled.insert(k) }   // put back: no longer a removal
                        guard let R else {
                            // Nothing (readable) in the sync folder. A copy synced before and unchanged since is not
                            // sent again: the folder may still be downloading a removal made on another Mac.
                            if M != nil, !changedHere {
                                wait("the sync folder does not show this document's history yet, so nothing was sent.")
                                continue
                            }
                            // New here, or changed here: send this Mac's copy.
                            try upload(Sealed(name: name, bytes: localData[name]!), rev: newRevision(), parent: M ?? "none")
                            record(versions.last!.tag, L); result.sent += 1; continue
                        }
                        if R.tag == M {
                            if changedHere {   // changed here only
                                try upload(Sealed(name: name, bytes: localData[name]!), rev: newRevision(), parent: R.tag)
                                record(versions.last!.tag, L); result.sent += 1
                            }
                            continue
                        }
                        let newer = M.map { descends(R, from: $0) } ?? true
                        if !R.isRemoval, content(R) == L {
                            // Same content on both sides. Remember the folder's revision only if it is newer than
                            // ours: an older revision with the same content (A, B, then A again) must not become
                            // the base, or the next partial view of the folder could roll the document back.
                            if newer { record(R.tag, L) }
                            continue
                        }
                        guard newer else {
                            // The sync folder shows only older revisions (not downloaded yet, or the newest is damaged).
                            wait("the sync folder does not show this Mac's latest version yet, so it was kept.")
                            continue
                        }
                        if !changedHere {
                            // Unchanged here, changed or removed on another Mac.
                            if R.isRemoval {
                                try removeFile(dir.appendingPathComponent(name))
                                record(R.tag, nil); result.removed += 1
                            } else {
                                try writeLocal(verify(R.tag)!.bytes, as: name, replace: true)
                                record(R.tag, content(R)); result.received += 1
                            }
                        } else {
                            // Changed here and elsewhere (or new here with history elsewhere): keep both.
                            if !R.isRemoval { try keepConflictCopy(verify(R.tag)!.bytes) }
                            try upload(Sealed(name: name, bytes: localData[name]!), rev: newRevision(), parent: R.tag)
                            record(versions.last!.tag, L); result.sent += 1
                        }
                    } else if pending.contains(k) {
                        // Removed in TimeCraft on this Mac. The removal stays pending until it is written.
                        guard let R else { wait("the sync folder does not show this document yet, so its removal is kept for later."); continue }
                        if R.isRemoval { handled.insert(k); record(R.tag, nil); continue }
                        if M == nil || R.tag == M {
                            try upload(Sealed(name: name, bytes: Data(), deleted: true), rev: removalTag(), parent: R.tag)
                            handled.insert(k); record(versions.last!.tag, nil); result.removed += 1
                        } else if descends(R, from: M!) {
                            // Edited on another Mac after it was removed here: the edit wins.
                            try writeLocal(verify(R.tag)!.bytes, as: name, replace: false)
                            handled.insert(k); record(R.tag, content(R)); result.received += 1
                        } else {
                            wait("the sync folder does not show this Mac's latest version yet, so its removal is kept for later.")
                        }
                    } else if let R {
                        if let M, R.tag != M, !descends(R, from: M) {
                            wait("the sync folder does not show this Mac's latest version yet.")
                            continue
                        }
                        if R.isRemoval { record(R.tag, nil); continue }
                        // New on another Mac, or missing here without being removed in TimeCraft: fetch it.
                        try writeLocal(verify(R.tag)!.bytes, as: name, replace: false)
                        if let M, !isRemovalRevision(M) { result.restored += 1 } else { result.received += 1 }
                        record(R.tag, content(R))
                    }
                } catch {
                    result.problems.append("\(name): \(error.localizedDescription)")
                }
            }
        }

        // Keep removals recorded during this pass (re-read), minus the ones handled.
        let recorded = loadState(local: local, remote: remote, key: key).pendingRemovals
        state.pendingRemovals = recorded.filter { !handled.contains($0) }
        do { try JSONEncoder().encode(state).write(to: stateURL(local), options: .atomic) }
        catch { result.problems.append("Sync state could not be saved (\(error.localizedDescription)).") }
        return result
    }

    func syncNow() {
        refreshForCurrentFolder()
        guard !isRunning, let k = key, let remote = SyncEngine.shared.folderURL, !Store.shared.loadFailed else { return }
        guard keyMatchesFolder(k) else {
            status = "The passphrase saved on this Mac does not fit this sync folder. Enter the passphrase again."
            return
        }
        isRunning = true
        status = "Syncing attachments…"
        let ids = Store.shared.data.entries.map(\.id)
        let local = Store.shared.folderURL
        queue.async {
            let r = Self.exchange(entries: ids, local: local, remote: remote, key: k)
            DispatchQueue.main.async {
                self.isRunning = false
                let time = Date().formatted(date: .omitted, time: .shortened)
                self.status = "Last checked \(time): \(r.summary)." + (r.problems.isEmpty ? "" : " \(r.problems.count) problem(s): " + r.problems.prefix(2).joined(separator: "; "))
            }
        }
    }
}

/// Settings › Sync section.
struct AttachmentSyncSettings: View {
    @ObservedObject var engine = AttachmentSync.shared
    @State private var passphrase = ""
    @State private var repeated = ""
    @State private var error = ""

    var body: some View {
        Section("Attachments (encrypted)") {
            if engine.hasKey {
                Toggle("Sync attachments automatically (every 10 minutes)", isOn: $engine.automatic)
                HStack {
                    Button(engine.isRunning ? "Syncing…" : "Sync Attachments Now") { engine.syncNow() }
                        .disabled(engine.isRunning)
                    Button("Forget Passphrase on This Mac") {
                        if confirm("Forget the attachment passphrase?", "Attachment sync stops on this Mac until you enter it again. Files are not deleted.", button: "Forget") {
                            engine.forgetKey()
                        }
                    }
                }
            } else {
                let joining = engine.folderHasPassphrase
                Text(joining
                     ? "Another Mac already encrypts attachments in this folder. Enter the same passphrase."
                     : "Choose a passphrase (at least 12 characters). Use the same one on each Mac. It cannot be recovered.")
                    .readingFont(-2)
                SecureField("Passphrase", text: $passphrase)
                if !joining { SecureField("Repeat passphrase", text: $repeated) }
                Button("Turn On Encrypted Attachment Sync") {
                    do {
                        try engine.usePassphrase(passphrase)
                        passphrase = ""; repeated = ""; error = ""
                        engine.syncNow()
                    } catch let e { error = e.localizedDescription }
                }
                .disabled(passphrase.isEmpty || (!joining && (passphrase.count < 12 || passphrase != repeated)))
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).readingFont(-2) }
            if !engine.status.isEmpty { Text(engine.status).readingFont(-2).foregroundStyle(.secondary) }
            Text("Documents are encrypted on this Mac before they reach the sync folder, file names included. An edited document replaces the older copy on your other Macs. A document you move to the Trash in TimeCraft goes to their Trash too; one that goes missing any other way is restored. If two Macs changed it, both versions are kept. Earlier versions stay in the sync folder.")
                .readingFont(-2).foregroundStyle(.secondary)
        }
        .onAppear { engine.refreshForCurrentFolder() }
    }
}
