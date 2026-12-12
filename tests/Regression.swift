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
            store.saveNow()
            store.backupNow()
            let after = try Data(contentsOf: url)
            precondition(store.loadFailed && bytes == after)
            print("PASS failed load leaves original untouched")
            return
        }
        let store = Store.shared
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
