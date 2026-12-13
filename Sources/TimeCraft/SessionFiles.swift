import SwiftUI
import UniformTypeIdentifiers

struct TransferError: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
}

enum SessionFiles {
    static let fm = FileManager.default
    static let extensions = Set("txt md markdown rtf csv json pdf doc docx ppt pptx xls xlsx pages numbers key jpg jpeg png heic webp gif zip".split(separator: " ").map(String.init))
    static func directory(_ root: URL, _ id: UUID) -> URL {
        root.appendingPathComponent("Attachments").appendingPathComponent(id.uuidString)
    }
    static func list(_ root: URL, _ id: UUID) throws -> [URL] {
        let dir = directory(root, id)
        guard fm.fileExists(atPath: dir.path) else { return [] }
        for folder in [dir.deletingLastPathComponent(), dir] {
            guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw TransferError("Linked folders are unsupported.")
            }
        }
        return try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    static func copy(_ src: URL, to root: URL, id: UUID) throws {
        let info = try src.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.isHidden != true,
              extensions.contains(src.pathExtension.lowercased()) else {
            throw TransferError("Unsupported document or link: " + src.lastPathComponent)
        }
        let dir = directory(root, id)
        for folder in [dir.deletingLastPathComponent(), dir] where fm.fileExists(atPath: folder.path) {
            if try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                throw TransferError("Linked folders are unsupported.")
            }
        }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.copyItem(at: src, to: dir.appendingPathComponent(src.lastPathComponent))
    }
}

struct SessionReview: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let id: UUID
    @State private var files: [URL] = []
    @State private var message = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Session files", systemImage: "paperclip").readingFont(1, bold: true)
                Spacer()
                Button("Attach copies…") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    panel.allowedContentTypes = SessionFiles.extensions.compactMap { UTType(filenameExtension: $0) }
                    if panel.runModal() == .OK {
                        perform { for url in panel.urls { try SessionFiles.copy(url, to: store.folderURL, id: id) } }
                    }
                }
            }
            Text("File changes apply immediately on this Mac. Use Data › Export Folder to transfer copies.").readingFont(-2)
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            List(files, id: \.self) { url in
                HStack {
                    Button(url.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Spacer()
                    Button("Move to Trash") {
                        if confirm("Trash the attached copy?", url.lastPathComponent, button: "Move to Trash") {
                            perform {
                                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                                AttachmentSync.shared.noteRemoval(entryID: id, name: url.lastPathComponent, local: store.folderURL)
                            }
                        }
                    }
                }.buttonStyle(.borderless)
            }.frame(height: 90)
            Divider()
            DiaryPromptView(entryID: id, remaining: 0) { dismiss() }
        }.padding().frame(width: 650, height: 690).onAppear { perform {} }
    }
    func perform(_ action: () throws -> Void) {
        message = ""
        do { try action() } catch { message = error.localizedDescription }
        do { files = try SessionFiles.list(store.folderURL, id) } catch { message = error.localizedDescription }
    }
}

struct ReviewList: View {
    @EnvironmentObject var store: Store
    let entries: [TimeEntry]
    @State private var selected: TimeEntry?
    var body: some View {
        DisclosureGroup("Sessions · comments and files (\(entries.count))") {
            LazyVStack(alignment: .leading) {
                ForEach(entries) { e in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(store.task(e.taskID)?.name ?? "Task").readingFont(0, bold: true)
                            Text(store.projectName(forTask: e.taskID) + " · " + e.start.formatted() + " · " + store.fmt(e.rawDuration())).readingFont(-2)
                            if !e.note.isEmpty { Text(e.note).lineLimit(2) }
                        }
                        Spacer()
                        Button { selected = e } label: { Label("Review", systemImage: "paperclip") }
                    }
                    Divider()
                }
            }
        }.sheet(item: $selected) { e in SessionReview(id: e.id) }
    }
}
