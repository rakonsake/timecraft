import SwiftUI
import AppKit

struct SyncSettingsView: View {
    @ObservedObject var sync = SyncEngine.shared

    var body: some View {
        Form {
            Section("Sync folder") {
                if let folder = sync.folderURL {
                    LabeledContent("Folder", value: folder.path)
                    LabeledContent("Last synced", value: sync.lastSync.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "Not yet")
                    if let err = sync.lastError {
                        Text(err).foregroundStyle(.red).readingFont(-2)
                    }
                    if let held = sync.heldDeletions {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("If you meant this (for example you deleted a big project, or restored an older backup), push the deletions. If not, restore a backup in the Data tab instead.")
                                .readingFont(-2)
                            Button("Push These \(held.count) Deletions Anyway") {
                                if confirm("Delete \(held.count) records on your other devices?",
                                           "They will be removed from every Mac that syncs with this folder. Each Mac keeps its own automatic backups.",
                                           button: "Push Deletions") {
                                    sync.pushHeldDeletionsAnyway()
                                }
                            }
                        }
                    }
                    HStack {
                        Button("Sync Now") { sync.syncNow() }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        Button("Change Folder…") { choose() }
                        Button("Stop Syncing") {
                            if confirm("Stop syncing this Mac?", "Your data stays on this Mac and in the folder. Other devices keep syncing with each other.", button: "Stop Syncing") {
                                sync.disconnect()
                            }
                        }
                    }
                } else {
                    Text("Share clients, projects, tasks, time entries and focus history between your Macs through a folder in iCloud Drive, Dropbox, OneDrive or Google Drive.")
                    Button("Choose Folder…") { choose() }
                }
                Text("TimeCraft keeps its files in a “\(SyncEngine.folderName)” folder inside the folder you choose. On your other Macs, choose the same folder. Settings stay separate on each Mac.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
            if sync.isEnabled {
                Section("Devices") {
                    LabeledContent(Host.current().localizedName ?? "This Mac", value: "this Mac")
                    if sync.devices.isEmpty {
                        Text("No other device has synced yet.").foregroundStyle(.secondary)
                    }
                    ForEach(sync.devices.sorted { $0.value.name < $1.value.name }, id: \.key) { _, info in
                        LabeledContent(info.name, value: info.lastChange.map { "last change \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "no changes yet")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose a folder in iCloud Drive, Dropbox, OneDrive or Google Drive."
        let iCloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if FileManager.default.fileExists(atPath: iCloud.path) { panel.directoryURL = iCloud }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let target = SyncEngine.syncFolder(for: url)
        guard confirm("Sync with “\(target.lastPathComponent)”?",
                      "TimeCraft backs up your data first, then merges this Mac's data with what other devices have already written there. Deletions made on other devices also apply here.",
                      button: "Start Syncing") else { return }
        sync.connect(to: url)
    }
}
