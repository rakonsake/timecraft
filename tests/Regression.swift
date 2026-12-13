import Foundation
import CryptoKit
import SwiftUI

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
        // 0.9 features
        precondition(Tags.parse("Meeting, #research,  meeting ,") == ["Meeting", "research"])
        let q = SmartQuery("review #Client-A project:web >1h is:billed -draft \"two words\" rating>=4")
        precondition(q.words == ["review", "two words"] && q.tags == ["Client-A"] && q.project == ["web"])
        precondition(q.minSeconds == 3600 && q.flags == ["billed"] && q.excluded == ["draft"] && q.minRating == 4)
        precondition(SmartQuery("<30m").maxSeconds == 1800 && SmartQuery("").isEmpty)
        print("PASS tags and smart search parsing")
        let csvText = "\u{FEFF}Date,Start,End,Project,Task,Note,Tags\r\n13/12/2569,09:00,10:30,Web,Design,\"Logo, v2\",\"ux; client\"\r\n12/12/2026,23:30,00:15,Web,Design,late,\r\n"
        let table = CSV.parse(csvText)
        precondition(table.count == 3 && table[1][5] == "Logo, v2")
        let mapping = table[0].map(ImportField.guess)
        precondition(mapping == [.date, .start, .end, .project, .task, .note, .tags])
        let (rows, problems) = CSVMapper.rows(table, mapping: mapping, order: .dmy, hasHeader: true)
        precondition(problems.isEmpty && rows.count == 2)
        let g = Calendar(identifier: .gregorian)
        precondition(g.component(.year, from: rows[0].start) == 2026 && rows[0].end.timeIntervalSince(rows[0].start) == 5400)
        precondition(rows[1].end.timeIntervalSince(rows[1].start) == 2700)   // past midnight
        precondition(rows[0].tags == ["ux", "client"])
        let plan1 = ImportEngine.plan(rows, into: store.data)
        precondition(plan1.entries.count == 2 && plan1.projects.count == 1 && plan1.tasks.count == 1)
        try ImportEngine.apply(plan1, to: store)
        let plan2 = ImportEngine.plan(rows, into: store.data)
        precondition(plan2.entries.isEmpty && plan2.duplicates == 2 && plan2.projects.isEmpty)
        print("PASS CSV import with Buddhist years, midnight, tags and duplicate skipping")
        var f = EntryFilter(); f.range.preset = .all; f.query = "#ux"
        precondition(store.filteredEntries(f).count == 1)
        f.query = "project:web >1h"
        precondition(store.filteredEntries(f).count == 1)
        f.query = ""; f.tag = "client"
        precondition(store.filteredEntries(f).count == 1)
        print("PASS filters by tag and smart search")
        let attKey = SymmetricKey(size: .bits256)
        let remoteRoot = root.appendingPathComponent("cloud")
        let peerRoot = root.appendingPathComponent("peer2")
        AttachmentSync.removeFile = { try FileManager.default.removeItem(at: $0) }
        func sync(_ local: URL, _ ids: [UUID] = [e.id], key: SymmetricKey = attKey) -> AttachmentSync.Result {
            AttachmentSync.exchange(entries: ids, local: local, remote: remoteRoot, key: key)
        }
        let r1 = sync(root)
        precondition(r1.sent >= 1 && r1.problems.isEmpty)
        let cloudFiles = try fm.subpathsOfDirectory(atPath: remoteRoot.path)
        precondition(!cloudFiles.contains { $0.contains("example") })   // names are not readable
        let r2 = sync(peerRoot)
        precondition(r2.received >= 1 && r2.problems.isEmpty)
        let mine = SessionFiles.directory(root, e.id).appendingPathComponent("example.md")
        let theirs = SessionFiles.directory(peerRoot, e.id).appendingPathComponent("example.md")
        precondition(fm.contentsEqual(atPath: theirs.path, andPath: file.path))
        let r3 = sync(peerRoot)
        precondition(r3.sent == 0 && r3.received == 0 && r3.removed == 0)
        let wrong = sync(root.appendingPathComponent("peer3"), key: SymmetricKey(size: .bits256))
        precondition(wrong.received == 0 && !wrong.problems.isEmpty)
        print("PASS encrypted attachment sync: hidden names, round trip, idempotent, wrong key rejected")
        // 0.9.6: an edited document reaches the other Macs, including a new one.
        try Data("edited here".utf8).write(to: mine)
        let r4 = sync(root)
        precondition(r4.sent == 1 && r4.conflicts == 0 && r4.problems.isEmpty)
        let r5 = sync(peerRoot)
        precondition(r5.received == 1 && (try? Data(contentsOf: theirs)) == Data("edited here".utf8))
        let freshRoot = root.appendingPathComponent("peer4")
        _ = sync(freshRoot)
        precondition((try? Data(contentsOf: SessionFiles.directory(freshRoot, e.id).appendingPathComponent("example.md"))) == Data("edited here".utf8))
        print("PASS edited attachment syncs its newest version")
        // Both Macs edit the same document: both versions are kept.
        try Data("A".utf8).write(to: mine)
        try Data("B".utf8).write(to: theirs)
        precondition(sync(root).sent == 1)
        let r7 = sync(peerRoot)
        precondition(r7.conflicts == 1)
        let peerCopy = SessionFiles.directory(peerRoot, e.id).appendingPathComponent("example (other Mac).md")
        precondition((try? Data(contentsOf: peerCopy)) == Data("A".utf8) && (try? Data(contentsOf: theirs)) == Data("B".utf8))
        _ = sync(root); _ = sync(peerRoot); _ = sync(root)
        let rootCopy = SessionFiles.directory(root, e.id).appendingPathComponent("example (other Mac).md")
        precondition((try? Data(contentsOf: mine)) == Data("B".utf8) && (try? Data(contentsOf: rootCopy)) == Data("A".utf8))
        print("PASS conflicting edits keep both copies")
        // A removed document is removed on the other Macs and does not come back.
        try fm.removeItem(at: theirs)
        precondition(sync(peerRoot).removed == 1)
        precondition(sync(root).removed == 1 && !fm.fileExists(atPath: mine.path))
        let r11 = sync(peerRoot)
        precondition(r11.received == 0 && !fm.fileExists(atPath: theirs.path))
        precondition(!fm.fileExists(atPath: SessionFiles.directory(freshRoot, e.id).appendingPathComponent("example.md").path) || sync(freshRoot).removed == 1)
        precondition(!fm.fileExists(atPath: SessionFiles.directory(freshRoot, e.id).appendingPathComponent("example.md").path))
        // Most documents vanishing at once is not spread to other Macs.
        let bulkID = UUID()
        let bulk = root.appendingPathComponent("peer5")
        let bulkDir = SessionFiles.directory(bulk, bulkID)
        try fm.createDirectory(at: bulkDir, withIntermediateDirectories: true)
        for i in 0..<12 { try Data("n\(i)".utf8).write(to: bulkDir.appendingPathComponent("n\(i).md")) }
        precondition(sync(bulk, [bulkID]).sent == 12)
        try fm.removeItem(at: bulkDir)
        let mass = sync(bulk, [bulkID])
        precondition(mass.removed == 0 && !mass.problems.isEmpty)
        precondition(sync(root.appendingPathComponent("peer6"), [bulkID]).received == 12)
        print("PASS removal syncs, does not come back, and a mass removal is held")
        // Two sessions in the same minute are both imported; importing again skips both.
        let t0 = Date(timeIntervalSince1970: 1_765_000_020)
        let quick = [ImportRow(project: "Quick", task: "Calls", start: t0, end: t0.addingTimeInterval(10), note: "First"),
                     ImportRow(project: "Quick", task: "Calls", start: t0.addingTimeInterval(20), end: t0.addingTimeInterval(30), note: "Second")]
        let q1 = ImportEngine.plan(quick, into: store.data)
        precondition(q1.entries.count == 2 && q1.duplicates == 0)
        try ImportEngine.apply(q1, to: store)
        let q2 = ImportEngine.plan(quick, into: store.data)
        precondition(q2.entries.isEmpty && q2.duplicates == 2 && q2.duplicateRows.count == 2)
        precondition(ImportEngine.plan(quick, into: store.data, skipExisting: false).entries.count == 2)
        print("PASS sessions within one minute import separately")
        // Focus figures follow the report's filter.
        let inScope = store.data.entries.first { $0.note == "First" }!
        let fNow = Date()
        store.data.focusIntervals.append(FocusInterval(taskID: inScope.taskID, phase: .work, start: fNow.addingTimeInterval(-600), end: fNow, completed: true, entryIDs: [inScope.id]))
        store.data.focusIntervals.append(FocusInterval(taskID: nil, phase: .work, start: fNow.addingTimeInterval(-1200), end: fNow.addingTimeInterval(-700), completed: true, entryIDs: [UUID()]))
        let scoped = FocusStats(store: store, interval: nil, onlyEntries: [inScope.id])
        let all = FocusStats(store: store, interval: nil)
        precondition(scoped.started == 1 && scoped.completed == 1 && all.started >= 2)
        print("PASS focus figures follow the report filter")
        let stats = FocusStats(store: store, interval: nil)
        precondition(stats.started >= 0 && stats.completionRate >= 0)
        let pdf = MainActor.assumeIsolated {
            PDFMaker.make(ReviewDocument(title: "Test", interval: DateInterval(start: Date().addingTimeInterval(-86400 * 400), end: Date()), previous: nil, includeDiary: true, forPrint: true).environmentObject(store))
        }
        precondition((pdf?.count ?? 0) > 1000 && pdf!.prefix(4) == Data("%PDF".utf8))
        print("PASS review PDF renders")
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
