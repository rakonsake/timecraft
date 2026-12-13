import SwiftUI
import CryptoKit
import Security

/// Encrypted attachment sync through the sync folder.
///
/// Each attached document is sealed with AES-256-GCM under a key derived from a passphrase you
/// choose (PBKDF2-SHA256, 600,000 rounds) and stored as
///     <sync folder>/Encrypted Attachments/<session UUID>/<opaque name>.tcf
/// The file name is a keyed hash, so neither names nor contents are readable in the cloud.
/// Every Mac uses the same passphrase; each keeps it in its own Keychain.
/// Files are only ever added, never deleted or overwritten, on either side.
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
        hasKey = key != nil
    }

    private func saveKeyToKeychain(_ k: SymmetricKey) {
        let raw = k.withUnsafeBytes { Data($0) }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: Self.keychainService,
                                   kSecAttrAccount as String: keychainAccount()]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = raw
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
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
        saveKeyToKeychain(k)
        key = k
        hasKey = true
        status = "Passphrase saved in this Mac's Keychain."
    }

    // MARK: Files

    static func opaqueName(_ entryID: UUID, _ fileName: String, key: SymmetricKey) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data((entryID.uuidString + "/" + fileName).utf8), using: key)
        return Data(mac).prefix(16).map { String(format: "%02x", $0) }.joined() + ".tcf"
    }

    struct Sealed: Codable { let name: String; let bytes: Data }

    static func seal(_ file: URL, entryID: UUID, key: SymmetricKey) throws -> Data {
        let payload = try PropertyListEncoder().encode(Sealed(name: file.lastPathComponent, bytes: Data(contentsOf: file)))
        guard let box = try AES.GCM.seal(payload, using: key, authenticating: magic + Data(entryID.uuidString.utf8)).combined else {
            throw SyncError(errorDescription: "Could not encrypt \(file.lastPathComponent).")
        }
        return magic + box
    }

    static func open(_ data: Data, entryID: UUID, key: SymmetricKey) throws -> Sealed {
        guard data.prefix(4) == magic else { throw SyncError(errorDescription: "Not a TimeCraft attachment.") }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(4))
        let plain = try AES.GCM.open(box, using: key, authenticating: magic + Data(entryID.uuidString.utf8))
        return try PropertyListDecoder().decode(Sealed.self, from: plain)
    }

    /// One pass both ways. Returns (sent, received, problems).
    static func exchange(entries: [UUID], local: URL, remote: URL, key: SymmetricKey) -> (Int, Int, [String]) {
        let fm = FileManager.default
        var sent = 0, received = 0
        var problems: [String] = []
        for id in entries {
            let remoteDir = remote.appendingPathComponent(folderName).appendingPathComponent(id.uuidString)
            // Send what the folder does not have.
            let localFiles = (try? SessionFiles.list(local, id)) ?? []
            for file in localFiles {
                let target = remoteDir.appendingPathComponent(opaqueName(id, file.lastPathComponent, key: key))
                guard !fm.fileExists(atPath: target.path) else { continue }
                do {
                    try fm.createDirectory(at: remoteDir, withIntermediateDirectories: true)
                    try seal(file, entryID: id, key: key).write(to: target, options: [.atomic])
                    sent += 1
                } catch { problems.append("\(file.lastPathComponent): \(error.localizedDescription)") }
            }
            // Receive what this Mac does not have.
            guard let remoteFiles = try? fm.contentsOfDirectory(at: remoteDir, includingPropertiesForKeys: nil) else { continue }
            let localNames = Set(localFiles.map(\.lastPathComponent))
            let localOpaque = Set(localFiles.map { opaqueName(id, $0.lastPathComponent, key: key) })
            for file in remoteFiles where file.pathExtension == "tcf" && !localOpaque.contains(file.lastPathComponent) {
                do {
                    let sealed = try open(Data(contentsOf: file), entryID: id, key: key)
                    let name = sealed.name
                    guard !name.hasPrefix("."), !name.contains("/"), SessionFiles.extensions.contains((name as NSString).pathExtension.lowercased()),
                          !localNames.contains(name) else { continue }
                    let dir = SessionFiles.directory(local, id)
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    try sealed.bytes.write(to: dir.appendingPathComponent(name), options: .withoutOverwriting)
                    received += 1
                } catch { problems.append("A file from another Mac could not be opened (\(error.localizedDescription)).") }
            }
        }
        return (sent, received, problems)
    }

    func syncNow() {
        guard !isRunning, let k = key, let remote = SyncEngine.shared.folderURL, !Store.shared.loadFailed else { return }
        isRunning = true
        status = "Syncing attachments…"
        let ids = Store.shared.data.entries.map(\.id)
        let local = Store.shared.folderURL
        queue.async {
            let (sent, received, problems) = Self.exchange(entries: ids, local: local, remote: remote, key: k)
            DispatchQueue.main.async {
                self.isRunning = false
                let time = Date().formatted(date: .omitted, time: .shortened)
                self.status = "Last checked \(time): sent \(sent), received \(received)." + (problems.isEmpty ? "" : " \(problems.count) problem(s): " + problems.prefix(2).joined(separator: "; "))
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
            Text("Documents are encrypted on this Mac before they reach the sync folder, file names included. Files are only added, never deleted, on either side.")
                .readingFont(-2).foregroundStyle(.secondary)
        }
    }
}
