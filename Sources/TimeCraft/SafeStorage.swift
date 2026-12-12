import SwiftUI
import CryptoKit

struct RecoveryView: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        VStack(spacing: 14) {
            Label("Recovery required", systemImage: "exclamationmark.triangle").font(.headline)
            Text(store.lastError ?? "Could not load data.")
            Text("Timers, editing and sync are paused. Restore a trusted TimeCraft backup to continue.")
            SettingsLink { Text("Open Settings → Data") }
            Button("Show backups") { NSWorkspace.shared.open(store.backupsURL) }
        }.padding().frame(minWidth: 300, maxWidth: 470)
    }
}

extension Store {
    @discardableResult
    func snapshot() throws -> URL {
        guard !loadFailed else { throw TransferError("Restore your data first.") }
        let result = try Self.writeSnapshot(data, from: folderURL, into: backupsURL)
        reportSkipped(result.skipped)
        return result.url
    }

    /// Shows which attachments a backup could not include. The backup itself still succeeded.
    func reportSkipped(_ skipped: [String]) {
        guard !skipped.isEmpty else { return }
        let list = skipped.prefix(3).joined(separator: "; ") + (skipped.count > 3 ? " …" : "")
        lastError = "Backup saved without \(skipped.count) attachment(s): \(list)"
    }

    struct SnapshotResult {
        let url: URL
        let skipped: [String]
    }

    /// Writes one backup (records + attachment copies) and touches nothing else, so it can run off the main thread.
    /// Attachment copies are APFS clones (FileManager.copyItem), so unchanged files take no extra disk space.
    /// A missing or unreadable attachment is skipped and reported instead of failing the whole backup.
    static func writeSnapshot(_ data: AppData, from root: URL, into backups: URL) throws -> SnapshotResult {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd_HHmmss_SSS"
        let url = backups.appendingPathComponent("data-\(fmt.string(from: Date()))-bundle-\(UUID()).json")
        let sidecar = url.deletingPathExtension().appendingPathExtension("files")
        let fm = FileManager.default
        // A private encoder: this runs on the backup queue, away from the shared one.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try fm.createDirectory(at: backups, withIntermediateDirectories: true)
            try fm.createDirectory(at: sidecar, withIntermediateDirectories: false)
            var hashes = [String: Data]()
            var skipped = [String]()
            for e in data.entries {
                let files: [URL]
                do { files = try SessionFiles.list(root, e.id) } catch {
                    skipped.append("session \(e.id.uuidString.prefix(8)): \(error.localizedDescription)")
                    continue
                }
                for file in files {
                    let copy = SessionFiles.directory(sidecar, e.id).appendingPathComponent(file.lastPathComponent)
                    do {
                        try SessionFiles.copy(file, to: sidecar, id: e.id)
                        hashes[e.id.uuidString + "/" + file.lastPathComponent] = try sha256(of: copy)
                    } catch {
                        try? fm.removeItem(at: copy)
                        skipped.append("\(file.lastPathComponent): \(error.localizedDescription)")
                    }
                }
            }
            try encoder.encode(hashes).write(to: sidecar.appendingPathComponent("checksums.json"), options: .atomic)
            try encoder.encode(data).write(to: url, options: .withoutOverwriting)
            return SnapshotResult(url: url, skipped: skipped)
        } catch {
            try? fm.removeItem(at: sidecar)
            throw error
        }
    }

    static func sha256(of url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1_048_576), !block.isEmpty { hash.update(data: block) }
        return Data(hash.finalize())
    }

    func recoverFiles(for restored: AppData, from url: URL) throws {
        let sidecar = url.deletingPathExtension().appendingPathExtension("files")
        guard FileManager.default.fileExists(atPath: sidecar.path) else {
            if url.lastPathComponent.contains("-bundle-") {
                throw TransferError("Missing companion .files folder. Keep it beside the backup.")
            }
            return
        }
        let manifest = try Data(contentsOf: sidecar.appendingPathComponent("checksums.json"))
        let checks = try Self.decoder.decode([String: Data].self, from: manifest)
        guard try Transfer.hashes(in: sidecar, for: restored) == checks else {
            throw TransferError("Attachment backup is incomplete or changed.")
        }
        try SessionFiles.mergeCopies(restored.entries, from: sidecar, to: folderURL)
    }
}

extension SessionFiles {
    /// Add missing documents only. Never overwrite or propagate deletions.
    @discardableResult
    static func mergeCopies(_ entries: [TimeEntry], from source: URL, to target: URL) throws -> Int {
        var added = 0
        for entry in entries {
            let files = try list(source, entry.id)
            guard !files.isEmpty else { continue }
            _ = try list(target, entry.id)
            for file in files {
                let dest = directory(target, entry.id).appendingPathComponent(file.lastPathComponent)
                if fm.fileExists(atPath: dest.path) {
                    guard fm.contentsEqual(atPath: file.path, andPath: dest.path) else {
                        throw TransferError("Different contents for \(file.lastPathComponent). Rename one copy first.")
                    }
                    continue
                }
                try copy(file, to: target, id: entry.id)
                added += 1
            }
        }
        return added
    }
}

struct AttachmentStorage: View {
    @EnvironmentObject var store: Store
    @State private var result = ""
    var body: some View {
        Button("Review files from deleted sessions…") {
            do {
                let fm = FileManager.default
                let dir = store.folderURL.appendingPathComponent("Attachments")
                guard fm.fileExists(atPath: dir.path) else { result = "No attachments."; return }
                let ids = Set(store.data.entries.map(\.id))
                let unused = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { url in
                    guard let id = UUID(uuidString: url.lastPathComponent) else { return false }
                    return !ids.contains(id)
                }
                result = "\(unused.count) folders without a session. Review in Finder before moving to Trash."
                if !unused.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(unused) }
            } catch { result = error.localizedDescription }
        }.disabled(store.loadFailed)
        if !result.isEmpty { Text(result).readingFont(-2) }
    }
}
