import Foundation

@main struct Regression {
    static func main() throws {
        guard let dir = ProcessInfo.processInfo.environment["TIMECRAFT_SUPPORT_DIR"], dir.contains("tc-fixture") else { fatalError() }
        let root = URL(fileURLWithPath: dir)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        if CommandLine.arguments.contains("broken") {
            let url = root.appendingPathComponent("data.json")
            let bytes = Data("{".utf8)
            try bytes.write(to: url)
            let store = Store.shared
            FocusEngine.shared.startWork(taskID: nil)
            precondition(!FocusEngine.shared.isActive)
            store.saveNow()
            store.backupNow()
            let after = try Data(contentsOf: url)
            precondition(store.loadFailed && bytes == after)
            print("PASS failed load leaves original untouched")
            return
        }
        let store = Store.shared
        precondition(fm.fileExists(atPath: store.fileURL.path))
        print("PASS initial database persisted")
        if let path = ProcessInfo.processInfo.environment["TIMECHECK_READONLY"] {
            let current = try Store.checkedData(Data(contentsOf: URL(fileURLWithPath: path)))
            print("PASS read-only validation projects",current.projects.count,"tasks",current.tasks.count,"entries",current.entries.count,"running",current.entries.filter { $0.isRunning }.count)
        }
        let midnight = Calendar.current.startOfDay(for: Date())
        var e = TimeEntry(taskID: UUID(), start: midnight.addingTimeInterval(-1800), end: midnight.addingTimeInterval(1800), note: "Review")
        e.diary = "ทดสอบ"
        let days = store.reportDays([e], within: nil)
        precondition(days.count == 2 && days.allSatisfy { store.duration($0) == 1800 })
        let today = store.reportDays([e], within: DateInterval(start: midnight, duration: 86400))
        precondition(today.count == 1 && store.duration(today[0]) == 1800)
        print("PASS overnight split and clipping")
        var d = AppData()
        d.entries = [e]
        d.tasks = [TaskItem(id: e.taskID, projectID: UUID(), name: "Test")]
        let src = root.appendingPathComponent("source")
        let file = root.appendingPathComponent("example.md")
        try Data("contents".utf8).write(to: file)
        try SessionFiles.copy(file, to: src, id: e.id)
        let folder = try Transfer.export(d, from: src, to: root)
        let decoded = try Transfer.read(folder)
        try Transfer.install(decoded, from: folder, store: store)
        store.data.entries[0].note = "local edit"
        try Transfer.install(decoded, from: folder, store: store)
        let copies = try SessionFiles.list(root, e.id)
        precondition(copies.count == 1 && fm.contentsEqual(atPath: file.path, andPath: copies[0].path))
        precondition(store.data.entries.count == 1 && store.data.entries[0].note == "local edit" && store.data.entries[0].diary == e.diary)
        print("PASS duplicate import, Thai diary and attachment round trip")
        let snap = try store.snapshot()
        try fm.removeItem(at: copies[0])
        try store.restore(from: snap)
        precondition(fm.contentsEqual(atPath: file.path, andPath: copies[0].path))
        print("PASS attachment restored from snapshot")
        let other = root.appendingPathComponent("peer")
        let sent = try SessionFiles.mergeCopies(d.entries, from: root, to: other)
        let resent = try SessionFiles.mergeCopies(d.entries, from: root, to: other)
        precondition(sent == 1 && resent == 0)
        print("PASS document exchange idempotent")
        let encrypted = try Vault.seal(d, root: root, password: "test-password-1")
        let unpacked = try Vault.unpack(encrypted, password: "test-password-1", to: root.appendingPathComponent("unpacked"))
        precondition(unpacked.entries.first?.diary == e.diary)
        do { _ = try Vault.unpack(encrypted, password: "test-password-2", to: other); fatalError() } catch {}
        var corrupt = encrypted
        corrupt[25] ^= 1
        do { _ = try Vault.unpack(corrupt, password: "test-password-1", to: other); fatalError() } catch {}
        print("PASS vault round trip, rejected bad password and corrupted archive")
        var remote = e
        remote.diary = "remote secret"
        remote.rating = 5
        remote.note = "shared work"
        let redacted = SyncEngine.entryJSON(remote, share: false)!
        precondition(!String(decoding: redacted, as: UTF8.self).contains("secret"))
        _ = SyncEngine.put(kind: "entry", json: redacted, into: &d, share: true)
        precondition(d.entries[0].diary == e.diary && d.entries[0].note == remote.note)
        _ = SyncEngine.put(kind: "entry", json: SyncEngine.entryJSON(remote, share: true)!, into: &d, share: false)
        precondition(d.entries[0].diary == e.diary && d.entries[0].rating == nil)
        print("PASS private diary preserved on send and receive")
        let stray = SessionFiles.directory(store.folderURL, e.id).appendingPathComponent("stray.exe")
        try Data("not a document".utf8).write(to: stray)
        let partial = try Store.writeSnapshot(store.data, from: store.folderURL, into: store.backupsURL)
        precondition(partial.skipped.count == 1 && partial.skipped[0].hasPrefix("stray.exe"))
        precondition(fm.fileExists(atPath: partial.url.path))
        try store.recoverFiles(for: store.data, from: partial.url)
        try fm.removeItem(at: stray)
        print("PASS backup skips an unreadable attachment and still restores")
        AppActivity.hold("test", true, reason: "test")
        precondition(AppActivity.held.contains("test"))
        AppActivity.hold("test", false, reason: "test")
        precondition(!AppActivity.held.contains("test"))
        print("PASS App Nap guard holds and releases")
        let exported = try SessionFiles.list(folder, e.id)[0]
        try Data("tampered".utf8).write(to: exported)
        do { _ = try Transfer.read(folder); fatalError() } catch is TransferError {}
        print("PASS changed file rejected")
        store.data.settings.focus.enabled = false
        store.data.settings.focus.focusOnStart = true
        TimerControl.start(taskID: e.taskID)
        precondition(!FocusEngine.shared.isActive && store.runningEntries.count == 1)
        print("PASS disabled Focus starts plain timer")
    }
}
