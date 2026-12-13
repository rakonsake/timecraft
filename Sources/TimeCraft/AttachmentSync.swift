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
/// Edits and removals sync; see "MARK: Files" for how versions and conflicts are kept.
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
    //     <name tag>-<milliseconds>-<version tag>.tcf      a version of the document
    //     <name tag>-<milliseconds>-deleted.tcf            the document was removed
    // The name tag is a keyed hash of the session and file name; the version tag is a keyed hash
    // of the content. The newest file in a series wins. Each Mac remembers which version it last
    // synced (attachment-sync-state.json next to data.json), which tells a local edit or removal
    // apart from a change made on another Mac. When both sides changed, both copies are kept.
    // Older versions stay in the sync folder.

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

    struct Sealed: Codable { let name: String; let bytes: Data; var deleted: Bool? = nil }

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

    /// What this Mac last synced, per "<session UUID>/<file name>": the version tag.
    struct State: Codable {
        var remote: String
        var keyID: String
        var files: [String: String] = [:]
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

    struct Version {
        let url: URL
        let millis: Int64
        let tag: String          // version tag, or "deleted"
        var isDeleted: Bool { tag == "deleted" }
    }

    struct Result {
        var sent = 0, received = 0, removed = 0, conflicts = 0
        var problems: [String] = []
        var summary: String {
            var parts = ["sent \(sent)", "received \(received)"]
            if removed > 0 { parts.append("removed \(removed)") }
            if conflicts > 0 { parts.append("\(conflicts) kept as both copies") }
            return parts.joined(separator: ", ")
        }
    }

    /// Stop rather than spread a mass removal: when most synced documents vanished from this Mac
    /// at once (for example the attachments folder went missing), nothing is removed elsewhere.
    static let massRemovalLimit = 10

    /// How a document removed on another Mac leaves this one: to the Trash, so it can be put back.
    static var removeFile: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    /// One pass both ways.
    static func exchange(entries: [UUID], local: URL, remote: URL, key: SymmetricKey, now: Date = Date()) -> Result {
        let fm = FileManager.default
        var result = Result()
        let keyID = tag("key-id", key: key)
        var state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL(local))))
            .flatMap { $0.remote == remote.standardizedFileURL.path && $0.keyID == keyID ? $0 : nil }
            ?? State(remote: remote.standardizedFileURL.path, keyID: keyID)
        var stamp = Int64(now.timeIntervalSince1970 * 1000)
        func nextStamp() -> Int64 { stamp += 1; return stamp }

        struct Removal { let id: UUID; let name: String; let remoteDir: URL; let nameTag: String; let after: Int64 }
        var removals: [Removal] = []

        for id in entries {
            let remoteDir = remote.appendingPathComponent(folderName).appendingPathComponent(id.uuidString)
            let prefix = id.uuidString + "/"
            // This Mac's documents and their version tags.
            let localFiles: [URL]
            do { localFiles = try SessionFiles.list(local, id).filter { !$0.hasDirectoryPath } }
            catch { result.problems.append("Session files could not be read (\(error.localizedDescription))."); continue }
            var localData = [String: Data]()
            for f in localFiles {
                do { localData[f.lastPathComponent] = try Data(contentsOf: f) }
                catch { result.problems.append("\(f.lastPathComponent): \(error.localizedDescription)") }
            }
            var localVer = [String: String]()
            for (name, data) in localData { localVer[name] = versionTag(id, name, content: data, key: key) }
            // The sync folder's versions, grouped by name tag.
            var groups = [String: [Version]]()
            if let items = try? fm.contentsOfDirectory(at: remoteDir, includingPropertiesForKeys: nil) {
                for u in items where u.pathExtension == "tcf" {
                    let parts = u.deletingPathExtension().lastPathComponent.split(separator: "-")
                    guard parts.count == 3, let ms = Int64(parts[1]) else { continue }
                    groups[String(parts[0]), default: []].append(Version(url: u, millis: ms, tag: String(parts[2])))
                }
            }
            func newest(_ nameTag: String) -> Version? {
                groups[nameTag]?.max { ($0.millis, $0.tag) < ($1.millis, $1.tag) }
            }
            // Every file name this pass has to consider.
            var names = Set(localData.keys)
            for k in state.files.keys where k.hasPrefix(prefix) { names.insert(String(k.dropFirst(prefix.count))) }
            let known = Dictionary(names.map { (opaqueName(id, $0, key: key), $0) }, uniquingKeysWith: { a, _ in a })
            for (nameTag, _) in groups where known[nameTag] == nil {
                guard let v = newest(nameTag), !v.isDeleted else { continue }
                do { names.insert(try open(Data(contentsOf: v.url), entryID: id, key: key).name) }
                catch { result.problems.append("A file from another Mac could not be opened (\(error.localizedDescription)).") }
            }

            func upload(_ name: String, _ data: Data, _ ver: String) throws {
                try fm.createDirectory(at: remoteDir, withIntermediateDirectories: true)
                let nameTag = opaqueName(id, name, key: key)
                stamp = max(stamp, groups[nameTag]?.map(\.millis).max() ?? 0)   // always newer than what is there
                let target = remoteDir.appendingPathComponent("\(nameTag)-\(nextStamp())-\(ver).tcf")
                try writeNew(seal(Sealed(name: name, bytes: data), entryID: id, key: key), to: target)
            }
            func download(_ v: Version, as name: String) throws -> Data {
                let sealed = try open(Data(contentsOf: v.url), entryID: id, key: key)
                guard sealed.name == name || sealed.deleted == true else { throw SyncError(errorDescription: "Unexpected file in the sync folder.") }
                return sealed.bytes
            }
            func valid(_ name: String) -> Bool {
                !name.hasPrefix(".") && !name.contains("/") && SessionFiles.extensions.contains((name as NSString).pathExtension.lowercased())
            }
            let dir = SessionFiles.directory(local, id)

            for name in names.sorted() where valid(name) {
                let k = prefix + name
                let L = localVer[name], M = state.files[k]
                let R = newest(opaqueName(id, name, key: key))
                do {
                    if let L {
                        guard let R else {
                            try upload(name, localData[name]!, L); state.files[k] = L; result.sent += 1; continue
                        }
                        if R.tag == L { state.files[k] = L; continue }
                        if L == M {
                            // Unchanged here, changed or removed on another Mac.
                            let file = dir.appendingPathComponent(name)
                            if R.isDeleted {
                                try removeFile(file)
                                state.files[k] = nil; result.removed += 1
                            } else {
                                let bytes = try download(R, as: name)
                                try bytes.write(to: file, options: .atomic)
                                state.files[k] = R.tag; result.received += 1
                            }
                        } else if M != nil && R.tag == M {
                            // Changed here only.
                            try upload(name, localData[name]!, L); state.files[k] = L; result.sent += 1
                        } else {
                            // Changed on both sides (or never synced here): keep both.
                            if !R.isDeleted {
                                let bytes = try download(R, as: name)
                                let copy = Self.conflictName(name, in: dir)
                                try bytes.write(to: dir.appendingPathComponent(copy), options: .withoutOverwriting)
                                result.received += 1
                            }
                            try upload(name, localData[name]!, L); state.files[k] = L
                            result.sent += 1; result.conflicts += 1
                        }
                    } else if let M {
                        // Synced before and now gone from this Mac.
                        guard let R else { state.files[k] = nil; continue }
                        if R.isDeleted { state.files[k] = nil }
                        else if R.tag == M { removals.append(Removal(id: id, name: name, remoteDir: remoteDir, nameTag: opaqueName(id, name, key: key), after: R.millis)) }
                        else {
                            // Edited on another Mac after it was removed here: the edit wins.
                            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                            try download(R, as: name).write(to: dir.appendingPathComponent(name), options: .withoutOverwriting)
                            state.files[k] = R.tag; result.received += 1
                        }
                    } else if let R, !R.isDeleted {
                        // New on another Mac.
                        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                        try download(R, as: name).write(to: dir.appendingPathComponent(name), options: .withoutOverwriting)
                        state.files[k] = R.tag; result.received += 1
                    }
                } catch {
                    result.problems.append("\(name): \(error.localizedDescription)")
                }
            }
        }

        let syncedCount = state.files.count
        if removals.count > massRemovalLimit && removals.count * 2 > syncedCount {
            result.problems.append("\(removals.count) synced documents are missing on this Mac, so nothing was removed on your other Macs. If you meant to remove them, remove fewer at a time.")
        } else {
            for r in removals {
                do {
                    stamp = max(stamp, r.after)
                    let target = r.remoteDir.appendingPathComponent("\(r.nameTag)-\(nextStamp())-deleted.tcf")
                    try writeNew(seal(Sealed(name: r.name, bytes: Data(), deleted: true), entryID: r.id, key: key), to: target)
                    state.files[r.id.uuidString + "/" + r.name] = nil
                    result.removed += 1
                } catch { result.problems.append("\(r.name): \(error.localizedDescription)") }
            }
        }
        do { try JSONEncoder().encode(state).write(to: stateURL(local), options: .atomic) }
        catch { result.problems.append("Sync state could not be saved (\(error.localizedDescription)).") }
        return result
    }

    /// "Notes.md" -> "Notes (other Mac).md", numbered when that exists too.
    static func conflictName(_ name: String, in dir: URL) -> String {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 1
        while true {
            let candidate = base + (n == 1 ? " (other Mac)" : " (other Mac \(n))") + (ext.isEmpty ? "" : "." + ext)
            if !FileManager.default.fileExists(atPath: dir.appendingPathComponent(candidate).path) { return candidate }
            n += 1
        }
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
            Text("Documents are encrypted on this Mac before they reach the sync folder, file names included. An edited document replaces the older copy on your other Macs, and a removed one goes to their Trash; if both Macs changed it, both copies are kept. Earlier versions stay in the sync folder.")
                .readingFont(-2).foregroundStyle(.secondary)
        }
        .onAppear { engine.refreshForCurrentFolder() }
    }
}
