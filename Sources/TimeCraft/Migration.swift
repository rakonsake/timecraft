import SwiftUI
import CryptoKit

extension Store {
    static func checkedData(_ raw: Data) throws -> AppData {
        let fields = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
        guard ["clients","projects","tasks","entries","focusIntervals"].contains(where: { fields?[$0] is [Any] }) else {
            throw TransferError("Unrecognized TimeCraft database.")
        }
        let d = try decoder.decode(AppData.self, from: raw)
        func unique<T: Identifiable>(_ rows: [T]) -> Bool { Set(rows.map(\.id)).count == rows.count }
        guard d.version == 1, unique(d.clients), unique(d.projects), unique(d.tasks), unique(d.entries), unique(d.focusIntervals),
              d.entries.allSatisfy({ (0...5).contains($0.rating ?? 0) }) else {
            throw TransferError("Unsupported version, duplicate IDs or invalid ratings.")
        }
        return d
    }
}

struct Transfer: Codable {
    let version: Int
    let database: Data
    let hashes: [String: Data]

    static func hashes(in root: URL, for data: AppData, copyingTo target: URL? = nil) throws -> [String: Data] {
        var result = [String: Data]()
        for e in data.entries {
            for url in try SessionFiles.list(root, e.id) {
                if let target { try SessionFiles.copy(url, to: target, id: e.id) }
                let info = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw TransferError("Invalid file.") }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                var hash = SHA256()
                while let block = try handle.read(upToCount: 1048576), !block.isEmpty { hash.update(data: block) }
                result[e.id.uuidString + "/" + url.lastPathComponent] = Data(hash.finalize())
            }
        }
        return result
    }

    static func export(_ data: AppData, from root: URL, to parent: URL) throws -> URL {
        guard data.entries.allSatisfy({ !$0.isRunning }) else { throw TransferError("Stop running timers before transferring.") }
        let folder = parent.appendingPathComponent("TimeCraft-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let t = Transfer(version: 1, database: try Store.encoder.encode(data),
                             hashes: try hashes(in: root, for: data, copyingTo: folder))
            try Store.encoder.encode(t).write(to: folder.appendingPathComponent("TimeCraft.json"), options: .atomic)
            return folder
        } catch { try? FileManager.default.removeItem(at: folder); throw error }
    }

    static func read(_ folder: URL) throws -> AppData {
        let raw = try Data(contentsOf: folder.appendingPathComponent("TimeCraft.json"))
        let t = try Store.decoder.decode(Self.self, from: raw)
        let d = try Store.checkedData(t.database)
        guard t.version == 1, d.entries.allSatisfy({ !$0.isRunning }),
              try hashes(in: folder, for: d) == t.hashes else {
            throw TransferError("Incomplete or changed transfer. Export a fresh folder.")
        }
        return d
    }

    static func merge(_ incoming: AppData, into original: AppData) -> AppData {
        var d = original
        func add<T: Identifiable>(_ rows: [T], to list: inout [T]) {
            let ids = Set(list.map(\.id))
            list += rows.filter { !ids.contains($0.id) }
        }
        add(incoming.clients, to: &d.clients)
        add(incoming.projects, to: &d.projects)
        add(incoming.tasks, to: &d.tasks)
        add(incoming.entries, to: &d.entries)
        add(incoming.focusIntervals, to: &d.focusIntervals)
        return d
    }

    static func install(_ incoming: AppData, from folder: URL, store: Store) throws {
        let merged = merge(incoming, into: store.data)
        try store.snapshot()
        var created = [URL]()
        do {
            for entry in incoming.entries {
                let existing = try SessionFiles.list(store.folderURL, entry.id)
                for file in try SessionFiles.list(folder, entry.id) {
                    let dest = SessionFiles.directory(store.folderURL, entry.id).appendingPathComponent(file.lastPathComponent)
                    if existing.contains(where: { $0.lastPathComponent == file.lastPathComponent }) {
                        guard FileManager.default.contentsEqual(atPath: file.path, andPath: dest.path) else {
                            throw TransferError("Different file with the same name: " + file.lastPathComponent)
                        }
                        continue
                    }
                    try SessionFiles.copy(file, to: store.folderURL, id: entry.id)
                    created.append(dest)
                }
            }
            try Store.encoder.encode(Store.personal(merged)).write(to: store.fileURL, options: .atomic)
            store.data = merged
        } catch {
            for file in created { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }
}

struct MigrationControls: View {
    @EnvironmentObject var store: Store
    @State private var message = ""
    @State private var vaultOpen = false
    @State private var importingVault = false
    var body: some View {
        Section("Transfer between Macs") {
            HStack {
                Button("Export Encrypted…") { importingVault = false; vaultOpen = true }
                Button("Import Encrypted…") { importingVault = true; vaultOpen = true }
            }.disabled(store.loadFailed)
            .sheet(isPresented: $vaultOpen) { VaultPanel(importing: importingVault) }
            Text("Folder transfers below are unencrypted and include diary and files. Import keeps existing IDs and local settings.").readingFont(-2)
            HStack {
                Button("Export Folder…") { choose(false) }
                Button("Import Folder…") { choose(true) }
            }.disabled(store.loadFailed)
            if !message.isEmpty { Text(message) }
        }
    }
    func choose(_ importing: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = importing ? "Choose Transfer" : "Export Here"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if importing {
                let d = try Transfer.read(url)
                let count = Transfer.merge(d, into: store.data).entries.count - store.data.entries.count
                guard confirm("Import \(count) new sessions and missing records?", "A snapshot will be saved first. Connected Macs receive records according to Sync settings. Files stay local.", button: "Import") else { return }
                try Transfer.install(d, from: url, store: store)
                message = "Import complete."
            } else {
                guard confirm("Export without a password?", "Anyone with this folder can read your diary and files.", button: "Export Folder") else { return }
                let folder = try Transfer.export(Store.personal(store.data), from: store.folderURL, to: url)
                NSWorkspace.shared.activateFileViewerSelecting([folder])
                message = "Exported " + folder.lastPathComponent
            }
        } catch { message = error.localizedDescription }
    }
}
