import SwiftUI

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
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd_HHmmss_SSS"
        let url = backupsURL.appendingPathComponent("data-\(fmt.string(from: Date()))-bundle-\(UUID()).json")
        let sidecar = url.deletingPathExtension().appendingPathExtension("files")
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: sidecar, withIntermediateDirectories: false)
            let hashes = try Transfer.hashes(in: folderURL, for: data, copyingTo: sidecar)
            try Self.encoder.encode(hashes).write(to: sidecar.appendingPathComponent("checksums.json"), options: .atomic)
            try Self.encoder.encode(data).write(to: url, options: .withoutOverwriting)
        } catch {
            try? fm.removeItem(at: sidecar)
            throw error
        }
        return url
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
