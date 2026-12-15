import SwiftUI
import CryptoKit
import CommonCrypto
import UniformTypeIdentifiers

/// TC01 + 16 random salt bytes + AES-GCM combined nonce, ciphertext and tag.
enum Vault {
    static let magic = Data("TC01".utf8)
    static let limit = 128 * 1024 * 1024
    struct Document: Codable {
        let id: UUID
        let name: String
        let bytes: Data
    }
    struct Payload: Codable {
        let database: Data
        let documents: [Document]
    }

    static func key(_ password: String, _ salt: Data) throws -> SymmetricKey {
        var raw = [UInt8](repeating: 0, count: 32)
        let status = password.withCString { pass in
            salt.withUnsafeBytes { bytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass, password.utf8.count,
                    bytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600000, &raw, 32)
            }
        }
        guard status == kCCSuccess else { throw TransferError("Could not derive archive key.") }
        return SymmetricKey(data: raw)
    }

    static func seal(_ data: AppData, root: URL, password: String) throws -> Data {
        guard password.count >= 12 else { throw TransferError("Use at least 12 characters.") }
        guard data.entries.allSatisfy({ !$0.isRunning }) else { throw TransferError("Stop timers before export.") }
        let db = try Store.encoder.encode(data)
        var size = db.count
        var files = [Document]()
        for entry in data.entries {
            for url in try SessionFiles.list(root, entry.id) {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, let n = info.fileSize,
                      n <= limit - size, SessionFiles.extensions.contains(url.pathExtension.lowercased()) else {
                    throw TransferError("Unsupported attachment or archive larger than 128 MiB.")
                }
                let bytes = try Data(contentsOf: url)
                size += bytes.count
                files.append(Document(id: entry.id, name: url.lastPathComponent, bytes: bytes))
            }
        }
        let payload = try PropertyListEncoder().encode(Payload(database: db, documents: files))
        guard payload.count <= limit else { throw TransferError("Archive exceeds 128 MiB. Use a private transfer folder.") }
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        let box = try AES.GCM.seal(payload, using: key(password, salt), authenticating: magic)
        guard let bytes = box.combined else { throw TransferError("Could not create archive.") }
        return magic + salt + bytes
    }

    static func unpack(_ archive: Data, password: String, to root: URL) throws -> AppData {
        guard archive.count >= 48, archive.count <= limit + 48, archive.prefix(4) == magic else {
            throw TransferError("Invalid archive.")
        }
        let box = try AES.GCM.SealedBox(combined: archive.dropFirst(20))
        let bytes = try AES.GCM.open(box, using: key(password, archive.subdata(in: 4..<20)), authenticating: magic)
        let payload = try PropertyListDecoder().decode(Payload.self, from: bytes)
        let d = try Store.checkedData(payload.database)
        let ids = Set(d.entries.map(\.id))
        for f in payload.documents {
            guard ids.contains(f.id), !f.name.hasPrefix("."), !f.name.contains("/"), !f.name.contains("\0"),
                  SessionFiles.extensions.contains((f.name as NSString).pathExtension.lowercased()) else {
                throw TransferError("Invalid archive document.")
            }
            let dir = SessionFiles.directory(root, f.id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try f.bytes.write(to: dir.appendingPathComponent(f.name), options: .withoutOverwriting)
        }
        return d
    }
}

struct VaultPanel: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let importing: Bool
    @State private var password = ""
    @State private var repeated = ""
    @State private var errorText = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(importing ? "Import encrypted archive" : "Export encrypted archive").font(.headline)
            SecureField("Password", text: $password)
            if !importing {
                SecureField("Repeat password", text: $repeated)
                Text("At least 12 characters. Includes diary and documents. Keep the password safe. It cannot be recovered. Maximum 128 MiB.")
            }
            if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Choose File…") {
                    do { try run() } catch { errorText = error.localizedDescription }
                }.disabled(importing ? password.isEmpty : password.count < 12 || password != repeated)
            }
        }.padding(24).frame(width: 460)
    }
    func run() throws {
        if importing {
            let panel = NSOpenPanel()
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: dir) }
            let data = try Vault.unpack(Data(contentsOf: url, options: .mappedIfSafe), password: password, to: dir)
            let count = Transfer.merge(data, into: store.data).entries.count - store.data.entries.count
            guard confirm("Import \(count) new sessions and missing records?", "Local records win. Your sync settings apply.", button: "Import") else { return }
            try Transfer.install(data, from: dir, store: store)
        } else {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "TimeCraft.tcvault"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try Vault.seal(Store.personal(store.data), root: store.folderURL, password: password).write(to: url, options: .atomic)
        }
        dismiss()
    }
}
