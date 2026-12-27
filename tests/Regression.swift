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
        /// The newest revision file in a session's sync folder (by the milliseconds in its name).
        func newestFile(_ dir: URL) throws -> URL {
            try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "tcf" }
                .max { Int64($0.lastPathComponent.split(separator: "-")[1])! < Int64($1.lastPathComponent.split(separator: "-")[1])! }!
        }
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
        let copyName = AttachmentSync.conflictName("example.md", tag: AttachmentSync.versionTag(e.id, "example.md", content: Data("A".utf8), key: attKey))
        let peerCopy = SessionFiles.directory(peerRoot, e.id).appendingPathComponent(copyName)
        precondition((try? Data(contentsOf: peerCopy)) == Data("A".utf8) && (try? Data(contentsOf: theirs)) == Data("B".utf8))
        _ = sync(root)   // one pass: the conflict copy was sent with the merge
        let rootCopy = SessionFiles.directory(root, e.id).appendingPathComponent(copyName)
        precondition((try? Data(contentsOf: mine)) == Data("B".utf8) && (try? Data(contentsOf: rootCopy)) == Data("A".utf8))
        print("PASS conflicting edits keep both copies")
        // A document moved to the Trash in TimeCraft is removed on the other Macs and does not come back.
        try fm.removeItem(at: theirs)
        try AttachmentSync.recordRemoval(local: peerRoot, remote: remoteRoot, key: attKey, entryID: e.id, name: "example.md")
        precondition(AttachmentSync.pendingRemovals(local: peerRoot, remote: remoteRoot, key: attKey).count == 1)
        precondition(sync(peerRoot).removed == 1 && AttachmentSync.pendingRemovals(local: peerRoot, remote: remoteRoot, key: attKey).isEmpty)
        precondition(sync(root).removed == 1 && !fm.fileExists(atPath: mine.path))
        let r11 = sync(peerRoot)
        precondition(r11.received == 0 && r11.restored == 0 && !fm.fileExists(atPath: theirs.path))
        let freshFile = SessionFiles.directory(freshRoot, e.id).appendingPathComponent("example.md")
        precondition(sync(freshRoot).removed == 1 && !fm.fileExists(atPath: freshFile.path))
        // A whole attachments folder going missing is restored, not spread as removals.
        let bulkID = UUID()
        let bulk = root.appendingPathComponent("peer5")
        let bulkDir = SessionFiles.directory(bulk, bulkID)
        try fm.createDirectory(at: bulkDir, withIntermediateDirectories: true)
        for i in 0..<12 { try Data("n\(i)".utf8).write(to: bulkDir.appendingPathComponent("n\(i).md")) }
        precondition(sync(bulk, [bulkID]).sent == 12)
        try fm.removeItem(at: bulkDir)
        let mass = sync(bulk, [bulkID])
        precondition(mass.removed == 0 && mass.restored == 12)
        precondition(sync(root.appendingPathComponent("peer6"), [bulkID]).received == 12)
        print("PASS removal in TimeCraft syncs and does not come back; a missing folder is restored")
        // ChatGPT's four 0.9.6 review scenarios, as checks.
        for scenario in ["unreadable", "damagedMarker", "offline", "missingDirectory"] {
            let aid = UUID()
            let a = root.appendingPathComponent(scenario + "A"), b = root.appendingPathComponent(scenario + "B")
            let ra = root.appendingPathComponent(scenario + "remoteA"), rb = root.appendingPathComponent(scenario + "remoteB")
            let adir = SessionFiles.directory(a, aid), bdir = SessionFiles.directory(b, aid)
            let af = adir.appendingPathComponent("demo.md"), bf = bdir.appendingPathComponent("demo.md")
            try fm.createDirectory(at: adir, withIntermediateDirectories: true)
            try Data("initial".utf8).write(to: af)
            func run(_ loc: URL, _ cloud: URL, _ t: Double) -> AttachmentSync.Result {
                AttachmentSync.exchange(entries: [aid], local: loc, remote: cloud, key: attKey, now: Date(timeIntervalSince1970: t))
            }
            precondition(run(a, ra, 1).sent == 1)
            let offline = scenario == "offline"
            if offline { try fm.copyItem(at: ra, to: rb) }
            precondition(run(b, offline ? rb : ra, 2).received == 1)
            let sub = AttachmentSync.folderName + "/" + aid.uuidString
            let ca = ra.appendingPathComponent(sub), cb = rb.appendingPathComponent(sub)
            switch scenario {
            case "offline":
                try Data("edit A".utf8).write(to: af)
                try Data("edit B".utf8).write(to: bf)
                precondition(run(a, ra, 3).sent == 1 && run(b, rb, 4).sent == 1)
                for (src, dst) in [(ca, cb), (cb, ca)] {
                    for item in try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) {
                        let to = dst.appendingPathComponent(item.lastPathComponent)
                        if !fm.fileExists(atPath: to.path) { try fm.copyItem(at: item, to: to) }
                    }
                }
                let ar = run(a, ra, 5), br = run(b, rb, 6)
                precondition(ar.conflicts == 1 && br.conflicts == 1)
                let copy = AttachmentSync.conflictName("demo.md", tag: AttachmentSync.versionTag(aid, "demo.md", content: Data("edit A".utf8), key: attKey))
                for d in [adir, bdir] {
                    precondition((try? Data(contentsOf: d.appendingPathComponent("demo.md"))) == Data("edit B".utf8))
                    precondition((try? Data(contentsOf: d.appendingPathComponent(copy))) == Data("edit A".utf8))
                }
                // Once merged, a further pass changes nothing on the main file.
                precondition(run(a, ra, 7).conflicts == 0)
            case "unreadable":
                try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: af.path)
                let ar = run(a, ra, 3)
                try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: af.path)
                precondition(ar.removed == 0 && !ar.problems.isEmpty)
                let br = run(b, ra, 4)
                precondition(br.removed == 0 && fm.fileExists(atPath: bf.path))
            case "missingDirectory":
                try fm.removeItem(at: adir)
                let ar = run(a, ra, 3)
                precondition(ar.removed == 0 && ar.restored == 1 && fm.fileExists(atPath: af.path))
                precondition(run(b, ra, 4).removed == 0 && fm.fileExists(atPath: bf.path))
            default:   // damagedMarker
                try fm.removeItem(at: af)
                try AttachmentSync.recordRemoval(local: a, remote: ra, key: attKey, entryID: aid, name: "demo.md")
                precondition(run(a, ra, 3).removed == 1)
                let marker = try fm.contentsOfDirectory(at: ca, includingPropertiesForKeys: nil).first {
                    $0.deletingPathExtension().lastPathComponent.split(separator: "-")[2].hasPrefix("x")
                }!
                try Data().write(to: marker)
                let br = run(b, ra, 4)
                precondition(br.removed == 0 && !br.problems.isEmpty && fm.fileExists(atPath: bf.path))
            }
        }
        print("PASS unreadable, missing, damaged removal and offline edits never lose a document")
        // 0.9.8: the sync folder showing only older versions never rolls a document back.
        do {
            let aid = UUID()
            let a = root.appendingPathComponent("rollA"), b = root.appendingPathComponent("rollB"), r = root.appendingPathComponent("rollRemote")
            let af = SessionFiles.directory(a, aid).appendingPathComponent("demo.md"), bf = SessionFiles.directory(b, aid).appendingPathComponent("demo.md")
            try fm.createDirectory(at: af.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("v1".utf8).write(to: af)
            func run(_ loc: URL, _ t: Double) -> AttachmentSync.Result {
                AttachmentSync.exchange(entries: [aid], local: loc, remote: r, key: attKey, now: Date(timeIntervalSince1970: t))
            }
            precondition(run(a, 1).sent == 1 && run(b, 2).received == 1)
            try Data("v2".utf8).write(to: af)
            precondition(run(a, 3).sent == 1 && run(b, 4).received == 1)
            let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
            let v2file = try newestFile(dirR)
            // Not downloaded yet: only v1 is visible.
            let hidden = root.appendingPathComponent("rollHidden.tcf")
            try fm.moveItem(at: v2file, to: hidden)
            let w1 = run(b, 5)
            precondition(w1.waiting == 1 && w1.received == 0 && (try? Data(contentsOf: bf)) == Data("v2".utf8))
            // Newest version damaged: still kept.
            try Data("garbage".utf8).write(to: v2file)
            let w2 = run(b, 6)
            precondition(w2.waiting == 1 && !w2.problems.isEmpty && (try? Data(contentsOf: bf)) == Data("v2".utf8))
            // Once the real file is back, nothing to do.
            try fm.removeItem(at: v2file)
            try fm.moveItem(at: hidden, to: v2file)
            let w3 = run(b, 7)
            precondition(w3.waiting == 0 && w3.received == 0 && (try? Data(contentsOf: bf)) == Data("v2".utf8))
        }
        print("PASS a sync folder showing older or damaged versions does not roll back a document")
        // 0.9.8: a removal waiting to be sent belongs to its sync folder and key.
        do {
            let aid = UUID()
            let a = root.appendingPathComponent("moveA"), r1 = root.appendingPathComponent("moveRemote1"), r2 = root.appendingPathComponent("moveRemote2")
            let af = SessionFiles.directory(a, aid).appendingPathComponent("demo.md")
            try fm.createDirectory(at: af.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: af)
            precondition(AttachmentSync.exchange(entries: [aid], local: a, remote: r1, key: attKey).sent == 1)
            try fm.copyItem(at: r1, to: r2)                      // another folder with the same document
            try fm.removeItem(at: af)
            try AttachmentSync.recordRemoval(local: a, remote: r1, key: attKey, entryID: aid, name: "demo.md")
            let other = AttachmentSync.exchange(entries: [aid], local: a, remote: r2, key: attKey)
            precondition(other.removed == 0 && fm.fileExists(atPath: af.path))
            let markers = try fm.contentsOfDirectory(atPath: r2.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString).path)
                .filter { $0.split(separator: "-").count == 4 && $0.split(separator: "-")[2].hasPrefix("x") }
            precondition(markers.isEmpty)
            // A removal recorded under another key is not used either.
            try fm.removeItem(at: af)
            try AttachmentSync.recordRemoval(local: a, remote: r2, key: SymmetricKey(size: .bits256), entryID: aid, name: "demo.md")
            precondition(AttachmentSync.exchange(entries: [aid], local: a, remote: r2, key: attKey).removed == 0)
        }
        print("PASS a pending removal does not carry over to another sync folder or key")
        // 0.9.9: ChatGPT's 0.9.8 review scenarios.
        do {
            func pair(_ tag: String) throws -> (UUID, URL, URL, URL, URL, URL) {
                let aid = UUID()
                let a = root.appendingPathComponent(tag + "A"), b = root.appendingPathComponent(tag + "B"), r = root.appendingPathComponent(tag + "Remote")
                let af = SessionFiles.directory(a, aid).appendingPathComponent("doc.md"), bf = SessionFiles.directory(b, aid).appendingPathComponent("doc.md")
                try fm.createDirectory(at: af.deletingLastPathComponent(), withIntermediateDirectories: true)
                return (aid, a, b, r, af, bf)
            }
            func run(_ aid: UUID, _ loc: URL, _ r: URL, _ t: Double) -> AttachmentSync.Result {
                AttachmentSync.exchange(entries: [aid], local: loc, remote: r, key: attKey, now: Date(timeIntervalSince1970: t))
            }
            // A -> B -> A, then the sync folder shows only up to B: no rollback to B.
            do {
                let (aid, a, b, r, af, bf) = try pair("aba")
                let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
                try Data("Original".utf8).write(to: af)
                precondition(run(aid, a, r, 1).sent == 1 && run(aid, b, r, 2).received == 1)
                try Data("Intermediate".utf8).write(to: af)
                precondition(run(aid, a, r, 3).sent == 1 && run(aid, b, r, 4).received == 1)
                try Data("Original".utf8).write(to: af)
                precondition(run(aid, a, r, 5).sent == 1 && run(aid, b, r, 6).received == 1)
                precondition((try? Data(contentsOf: bf)) == Data("Original".utf8))
                let v3 = try newestFile(dirR), hidden = root.appendingPathComponent("abaHidden.tcf")
                try fm.moveItem(at: v3, to: hidden)
                let w = run(aid, b, r, 7)
                precondition(w.waiting == 1 && w.received == 0 && (try? Data(contentsOf: bf)) == Data("Original".utf8))
                try fm.moveItem(at: hidden, to: v3)
            }
            // Removed, then put back with the same content; the folder lags: not removed again.
            do {
                let (aid, a, b, r, af, bf) = try pair("back")
                let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
                try Data("Doc".utf8).write(to: af)
                precondition(run(aid, a, r, 1).sent == 1 && run(aid, b, r, 2).received == 1)
                try fm.removeItem(at: af)
                try AttachmentSync.recordRemoval(local: a, remote: r, key: attKey, entryID: aid, name: "doc.md")
                precondition(run(aid, a, r, 3).removed == 1 && run(aid, b, r, 4).removed == 1 && !fm.fileExists(atPath: bf.path))
                try Data("Doc".utf8).write(to: af)
                precondition(run(aid, a, r, 5).sent == 1 && run(aid, b, r, 6).received == 1 && fm.fileExists(atPath: bf.path))
                let back = try newestFile(dirR), hidden = root.appendingPathComponent("backHidden.tcf")
                try fm.moveItem(at: back, to: hidden)
                let w = run(aid, b, r, 7)
                precondition(w.waiting == 1 && w.removed == 0 && fm.fileExists(atPath: bf.path))
                try fm.moveItem(at: hidden, to: back)
            }
            // Removed while the folder does not show the document: the removal waits, then is sent.
            do {
                let (aid, a, b, r, af, bf) = try pair("late")
                let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
                try Data("Doc".utf8).write(to: af)
                precondition(run(aid, a, r, 1).sent == 1 && run(aid, b, r, 2).received == 1)
                let away = root.appendingPathComponent("lateAway")
                try fm.moveItem(at: dirR, to: away)
                try fm.removeItem(at: af)
                try AttachmentSync.recordRemoval(local: a, remote: r, key: attKey, entryID: aid, name: "doc.md")
                let w = run(aid, a, r, 3)
                precondition(w.waiting == 1 && w.removed == 0)
                precondition(AttachmentSync.pendingRemovals(local: a, remote: r, key: attKey).count == 1)
                try fm.moveItem(at: away, to: dirR)
                precondition(run(aid, a, r, 4).removed == 1 && AttachmentSync.pendingRemovals(local: a, remote: r, key: attKey).isEmpty)
                precondition(!fm.fileExists(atPath: af.path))
                precondition(run(aid, b, r, 5).removed == 1 && !fm.fileExists(atPath: bf.path))
            }
        }
        print("PASS revisions are unique: no rollback after A-B-A or after putting a document back; removals wait for the folder")
        // 0.9.9: reconnecting record sync reads the folder first.
        do {
            let engine = SyncEngine.shared
            let syncDir = root.appendingPathComponent("records/" + SyncEngine.folderName)
            try fm.createDirectory(at: syncDir, withIntermediateDirectories: true)
            let shared = Client(name: "Initial"), solo = Client(name: "Solo"), both = Client(name: "Both")
            store.data.clients += [shared, solo, both]
            engine.connect(to: syncDir)
            precondition(engine.lastError == nil && engine.isEnabled)
            engine.disconnect()
            precondition(!engine.isEnabled)
            // While apart: another device renames two clients; this Mac edits two (one of them the same).
            func line(_ c: Client, _ name: String, _ dt: Double) -> String {
                "{\"d\":\"other\",\"id\":\"\(c.id.uuidString.lowercased())\",\"k\":\"client\",\"t\":\(String(format: "%.3f", Date().timeIntervalSince1970 + dt)),\"rec\":{\"id\":\"\(c.id.uuidString)\",\"name\":\"\(name)\",\"notes\":\"\"}}\n"
            }
            try (line(shared, "Updated Remotely", 5) + line(both, "Both Remote", 5)).write(to: syncDir.appendingPathComponent("other.jsonl"), atomically: true, encoding: .utf8)
            if let i = store.data.clients.firstIndex(where: { $0.id == solo.id }) { store.data.clients[i].name = "Solo Edited" }
            if let i = store.data.clients.firstIndex(where: { $0.id == both.id }) { store.data.clients[i].name = "Both Local" }
            engine.connect(to: syncDir)
            precondition(engine.lastError == nil)
            func name(_ c: Client) -> String? { store.data.clients.first { $0.id == c.id }?.name }
            precondition(name(shared) == "Updated Remotely")      // not overwritten by the old local copy
            precondition(name(solo) == "Solo Edited")              // a change made here while apart is kept
            precondition(name(both) == "Both Remote" && engine.joinConflicts == 1)
            let own = try String(contentsOf: syncDir.appendingPathComponent("\(engine.deviceID).jsonl"))
            let sharedID = shared.id.uuidString.lowercased()
            precondition(own.split(separator: "\n").filter { $0.contains(sharedID) }.count == 1)   // only the first push
            precondition(own.contains("Solo Edited"))
            engine.disconnect()
        }
        print("PASS reconnecting record sync never overwrites newer changes with old data")
        // 0.9.10: the sync folder showing history in pieces (only V1, then V1+V2) never rolls back.
        do {
            func byAge(_ dir: URL) throws -> [URL] {
                try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "tcf" }
                    .sorted { Int64($0.lastPathComponent.split(separator: "-")[1])! < Int64($1.lastPathComponent.split(separator: "-")[1])! }
            }
            for removal in [false, true] {
                let aid = UUID(), tag = removal ? "pieceRm" : "pieceAba"
                let a = root.appendingPathComponent(tag + "A"), b = root.appendingPathComponent(tag + "B"), r = root.appendingPathComponent(tag + "Remote")
                let af = SessionFiles.directory(a, aid).appendingPathComponent("doc.md"), bf = SessionFiles.directory(b, aid).appendingPathComponent("doc.md")
                let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
                try fm.createDirectory(at: af.deletingLastPathComponent(), withIntermediateDirectories: true)
                func run(_ loc: URL, _ t: Double) -> AttachmentSync.Result {
                    AttachmentSync.exchange(entries: [aid], local: loc, remote: r, key: attKey, now: Date(timeIntervalSince1970: t))
                }
                try Data("Original".utf8).write(to: af)
                precondition(run(a, 1).sent == 1 && run(b, 2).received == 1)
                if removal {
                    try fm.removeItem(at: af)
                    try AttachmentSync.recordRemoval(local: a, remote: r, key: attKey, entryID: aid, name: "doc.md")
                    precondition(run(a, 3).removed == 1 && run(b, 4).removed == 1)
                } else {
                    try Data("Intermediate".utf8).write(to: af)
                    precondition(run(a, 3).sent == 1 && run(b, 4).received == 1)
                }
                try Data("Original".utf8).write(to: af)
                precondition(run(a, 5).sent == 1 && run(b, 6).received == 1)
                let files = try byAge(dirR)
                precondition(files.count == 3)
                let park = root.appendingPathComponent(tag + "Park")
                try fm.createDirectory(at: park, withIntermediateDirectories: true)
                // The folder shows only V1, then V1 and V2, then everything.
                for f in files.dropFirst() { try fm.moveItem(at: f, to: park.appendingPathComponent(f.lastPathComponent)) }
                _ = run(b, 7)
                precondition((try? Data(contentsOf: bf)) == Data("Original".utf8))
                try fm.moveItem(at: park.appendingPathComponent(files[1].lastPathComponent), to: files[1])
                let w = run(b, 8)
                precondition(w.waiting == 1 && w.received == 0 && w.removed == 0 && (try? Data(contentsOf: bf)) == Data("Original".utf8))
                try fm.moveItem(at: park.appendingPathComponent(files[2].lastPathComponent), to: files[2])
                let done = run(b, 9)
                precondition(done.waiting == 0 && done.received == 0 && done.removed == 0 && (try? Data(contentsOf: bf)) == Data("Original".utf8))
            }
        }
        print("PASS history arriving in pieces never rolls back or removes a document, even when content repeats")
        // 0.9.11: versions arriving out of order (V3 before V2), hidden removals, and older files without history.
        do {
            func setup(_ tag: String) throws -> (UUID, URL, URL, URL, URL, URL, URL) {
                let aid = UUID()
                let a = root.appendingPathComponent(tag + "A"), b = root.appendingPathComponent(tag + "B"), r = root.appendingPathComponent(tag + "Remote")
                let af = SessionFiles.directory(a, aid).appendingPathComponent("doc.md"), bf = SessionFiles.directory(b, aid).appendingPathComponent("doc.md")
                let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
                try fm.createDirectory(at: af.deletingLastPathComponent(), withIntermediateDirectories: true)
                return (aid, a, b, r, af, bf, dirR)
            }
            func exch(_ aid: UUID, _ loc: URL, _ r: URL, _ t: Double) -> AttachmentSync.Result {
                AttachmentSync.exchange(entries: [aid], local: loc, remote: r, key: attKey, now: Date(timeIntervalSince1970: t))
            }
            func tcf(_ dir: URL) -> [URL] {
                ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "tcf" }
                    .sorted { Int64($0.lastPathComponent.split(separator: "-")[1])! < Int64($1.lastPathComponent.split(separator: "-")[1])! }
            }
            func conflictCopies(_ loc: URL, _ aid: UUID) -> Int {
                ((try? fm.contentsOfDirectory(atPath: SessionFiles.directory(loc, aid).path)) ?? []).filter { $0.contains("(conflict") }.count
            }
            func text(_ f: URL) -> String? { (try? Data(contentsOf: f)).map { String(decoding: $0, as: UTF8.self) } }

            // Case 1 and 3: V1 -> V2 -> V3 where V3 is a removal or an edit; Mac B (at V1) sees V1 and V3 before V2.
            for removal in [true, false] {
                let (aid, a, b, r, af, bf, dirR) = try setup(removal ? "ooRm" : "ooEdit")
                try Data("Original".utf8).write(to: af)
                precondition(exch(aid, a, r, 1).sent == 1 && exch(aid, b, r, 2).received == 1)
                try Data("Edited".utf8).write(to: af)
                precondition(exch(aid, a, r, 3).sent == 1)
                if removal {
                    try fm.removeItem(at: af)
                    try AttachmentSync.recordRemoval(local: a, remote: r, key: attKey, entryID: aid, name: "doc.md")
                    precondition(exch(aid, a, r, 4).removed == 1)
                } else {
                    try Data("Final".utf8).write(to: af)
                    precondition(exch(aid, a, r, 4).sent == 1)
                }
                let files = tcf(dirR)
                precondition(files.count == 3)
                let park = root.appendingPathComponent((removal ? "ooRm" : "ooEdit") + "Park")
                try fm.createDirectory(at: park, withIntermediateDirectories: true)
                let v2 = park.appendingPathComponent(files[1].lastPathComponent)
                try fm.moveItem(at: files[1], to: v2)
                let early = exch(aid, b, r, 5)
                precondition(early.conflicts == 0 && early.waiting == 0)
                precondition(removal ? (early.removed == 1 && text(bf) == nil) : (early.received == 1 && text(bf) == "Final"))
                try fm.moveItem(at: v2, to: files[1])
                for t in 6...8 {
                    let x = exch(aid, b, r, Double(t)), y = exch(aid, a, r, Double(t) + 0.5)
                    precondition(x.conflicts == 0 && y.conflicts == 0 && x.received + x.restored + y.received + y.restored == 0)
                }
                precondition(text(af) == (removal ? nil : "Final") && text(bf) == (removal ? nil : "Final"))
                precondition(conflictCopies(a, aid) == 0 && conflictCopies(b, aid) == 0)
            }

            // Case 2: after both Macs removed the document, the sync folder hides the removal for a while.
            do {
                let (aid, a, b, r, af, bf, dirR) = try setup("hideRm")
                try Data("Original".utf8).write(to: af)
                precondition(exch(aid, a, r, 1).sent == 1 && exch(aid, b, r, 2).received == 1)
                try Data("Edited".utf8).write(to: af)
                precondition(exch(aid, a, r, 3).sent == 1 && exch(aid, b, r, 4).received == 1)
                try fm.removeItem(at: af)
                try AttachmentSync.recordRemoval(local: a, remote: r, key: attKey, entryID: aid, name: "doc.md")
                precondition(exch(aid, a, r, 5).removed == 1 && exch(aid, b, r, 6).removed == 1)
                let removalFile = tcf(dirR).last!
                let hidden = root.appendingPathComponent("hideRmPark-" + removalFile.lastPathComponent)
                try fm.moveItem(at: removalFile, to: hidden)
                for (loc, t) in [(a, 7.0), (b, 8.0)] {
                    let x = exch(aid, loc, r, t)
                    precondition(x.received == 0 && x.restored == 0 && x.waiting == 1)
                }
                precondition(text(af) == nil && text(bf) == nil)
                try fm.moveItem(at: hidden, to: removalFile)
                for (loc, t) in [(a, 9.0), (b, 10.0)] {
                    let x = exch(aid, loc, r, t)
                    precondition(x.received == 0 && x.restored == 0 && x.waiting == 0 && x.removed == 0)
                }
                precondition(text(af) == nil && text(bf) == nil)
                // Putting it back afterwards still works, and reaches the other Mac.
                try Data("Back".utf8).write(to: af)
                precondition(exch(aid, a, r, 11).sent == 1 && exch(aid, b, r, 12).received == 1 && text(bf) == "Back")
            }

            // Versions written before 0.9.11 carry no history: wait for the missing one instead of making a conflict copy.
            do {
                let (aid, _, b, r, _, bf, dirR) = try setup("legacy")
                let nameTag = AttachmentSync.opaqueName(aid, "doc.md", key: attKey)
                try fm.createDirectory(at: dirR, withIntermediateDirectories: true)
                func put(_ ms: Int64, _ rev: String, _ parent: String, _ body: String) throws -> URL {
                    let u = dirR.appendingPathComponent("\(nameTag)-\(ms)-\(rev)-\(parent).tcf")
                    try AttachmentSync.seal(.init(name: "doc.md", bytes: Data(body.utf8)), entryID: aid, key: attKey).write(to: u)
                    return u
                }
                let r1 = "r" + String(repeating: "1", count: 31), r2 = "r" + String(repeating: "2", count: 31), r3 = "r" + String(repeating: "3", count: 31)
                _ = try put(1000, r1, "none", "Original")
                precondition(exch(aid, b, r, 2).received == 1)
                _ = try put(3000, r3, r2, "Final")
                let w = exch(aid, b, r, 4)
                precondition(w.waiting == 1 && w.conflicts == 0 && text(bf) == "Original" && conflictCopies(b, aid) == 0)
                let v2 = try put(2000, r2, r1, "Edited")
                let g = exch(aid, b, r, 5)
                precondition(g.received == 1 && g.conflicts == 0 && text(bf) == "Final")
                _ = v2
                // A gap that never fills does not block the document for ever.
                let (aid2, _, b2, r2Root, _, bf2, dirR2) = try setup("legacyLost")
                let tag2 = AttachmentSync.opaqueName(aid2, "doc.md", key: attKey)
                try fm.createDirectory(at: dirR2, withIntermediateDirectories: true)
                try AttachmentSync.seal(.init(name: "doc.md", bytes: Data("Original".utf8)), entryID: aid2, key: attKey).write(to: dirR2.appendingPathComponent("\(tag2)-1000-\(r1)-none.tcf"))
                precondition(exch(aid2, b2, r2Root, 2).received == 1)
                try AttachmentSync.seal(.init(name: "doc.md", bytes: Data("Final".utf8)), entryID: aid2, key: attKey).write(to: dirR2.appendingPathComponent("\(tag2)-3000-\(r3)-\(r2).tcf"))
                precondition(exch(aid2, b2, r2Root, 4).waiting == 1)
                let late = exch(aid2, b2, r2Root, 4 * 24 * 3600)
                precondition(late.waiting == 0 && text(bf2) == "Final")
            }
        }
        print("PASS versions arriving out of order, hidden removals and old versions without history never revive, roll back or split a document")
        // 0.9.12: an empty-looking sync folder, and history gaps timed from when this Mac first sees them.
        do {
            func exch(_ aid: UUID, _ loc: URL, _ r: URL, _ t: Double) -> AttachmentSync.Result {
                AttachmentSync.exchange(entries: [aid], local: loc, remote: r, key: attKey, now: Date(timeIntervalSince1970: t))
            }
            func text(_ f: URL) -> String? { (try? Data(contentsOf: f)).map { String(decoding: $0, as: UTF8.self) } }
            func copies(_ loc: URL, _ aid: UUID) -> Int {
                ((try? fm.contentsOfDirectory(atPath: SessionFiles.directory(loc, aid).path)) ?? []).filter { $0.contains("(conflict") }.count
            }
            // Empty replica: Mac A removes the document while Mac B's sync folder shows none of its history yet.
            do {
                let aid = UUID()
                let a = root.appendingPathComponent("emptyA"), b = root.appendingPathComponent("emptyB"), r = root.appendingPathComponent("emptyRemote")
                let af = SessionFiles.directory(a, aid).appendingPathComponent("doc.md"), bf = SessionFiles.directory(b, aid).appendingPathComponent("doc.md")
                let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
                try fm.createDirectory(at: af.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("Original".utf8).write(to: af)
                precondition(exch(aid, a, r, 1).sent == 1 && exch(aid, b, r, 2).received == 1)
                try fm.removeItem(at: af)
                try AttachmentSync.recordRemoval(local: a, remote: r, key: attKey, entryID: aid, name: "doc.md")
                precondition(exch(aid, a, r, 3).removed == 1)
                let away = root.appendingPathComponent("emptyAway")
                try fm.moveItem(at: dirR, to: away)
                let w = exch(aid, b, r, 4)
                precondition(w.sent == 0 && w.waiting == 1 && text(bf) == "Original")
                precondition(!fm.fileExists(atPath: dirR.path) || ((try? fm.contentsOfDirectory(atPath: dirR.path)) ?? []).isEmpty)
                if fm.fileExists(atPath: dirR.path) { try fm.removeItem(at: dirR) }
                try fm.moveItem(at: away, to: dirR)
                precondition(exch(aid, b, r, 5).removed == 1 && text(bf) == nil)
                for t in 6...8 {
                    let x = exch(aid, a, r, Double(t)), y = exch(aid, b, r, Double(t) + 0.5)
                    precondition(x.sent + y.sent + x.received + y.received + x.restored + y.restored == 0)
                }
                precondition(text(af) == nil && text(bf) == nil)
                // An edit made here while the folder looks empty is still sent.
                let cid = UUID()
                let cf = SessionFiles.directory(a, cid).appendingPathComponent("note.md")
                try fm.createDirectory(at: cf.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("One".utf8).write(to: cf)
                precondition(exch(cid, a, r, 9).sent == 1)
                let cdir = r.appendingPathComponent(AttachmentSync.folderName + "/" + cid.uuidString)
                try fm.moveItem(at: cdir, to: root.appendingPathComponent("emptyAway2"))
                try Data("Two".utf8).write(to: cf)
                precondition(exch(cid, a, r, 10).sent == 1)
            }
            // A gap in pre-0.9.11 history is timed from when this Mac first sees it, even for old versions,
            // and once the wait is over an older version is not brought back over a newer removal.
            do {
                let aid = UUID()
                let b = root.appendingPathComponent("gapB"), r = root.appendingPathComponent("gapRemote")
                let bf = SessionFiles.directory(b, aid).appendingPathComponent("doc.md")
                let dirR = r.appendingPathComponent(AttachmentSync.folderName + "/" + aid.uuidString)
                try fm.createDirectory(at: dirR, withIntermediateDirectories: true)
                let nameTag = AttachmentSync.opaqueName(aid, "doc.md", key: attKey)
                let r1 = "r" + String(repeating: "4", count: 31), r2 = "r" + String(repeating: "5", count: 31), x3 = "x" + String(repeating: "6", count: 31)
                try AttachmentSync.seal(.init(name: "doc.md", bytes: Data("Original".utf8)), entryID: aid, key: attKey)
                    .write(to: dirR.appendingPathComponent("\(nameTag)-1000-\(r1)-none.tcf"))
                precondition(exch(aid, b, r, 2).received == 1)
                try AttachmentSync.seal(.init(name: "doc.md", bytes: Data(), deleted: true), entryID: aid, key: attKey)
                    .write(to: dirR.appendingPathComponent("\(nameTag)-3000-\(x3)-\(r2).tcf"))
                let day = 24.0 * 3600
                let first = exch(aid, b, r, 10 * day)           // versions are days old, but the gap is new here
                precondition(first.waiting == 1 && text(bf) == "Original")
                precondition(exch(aid, b, r, 12 * day).waiting == 1 && text(bf) == "Original")
                let late = exch(aid, b, r, 13.5 * day)
                precondition(late.waiting == 0 && late.removed == 1 && late.conflicts == 0 && text(bf) == nil && copies(b, aid) == 0)
                for t in 0..<3 {
                    let x = exch(aid, b, r, 14 * day + Double(t))
                    precondition(x.received + x.restored + x.sent == 0 && text(bf) == nil)
                }
            }
        }
        print("PASS an empty-looking sync folder never revives a removed document; history gaps wait from first sight and never revive a removal")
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
        var nb = EntryFilter(); nb.includeNonBillable = false
        precondition(nb.isNarrowed && !EntryFilter().isNarrowed)
        print("PASS focus figures follow the report filter, including Non-billable")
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
        try alarmSounds()
        store.data.settings.focus.enabled = false
        store.data.settings.focus.focusOnStart = true
        TimerControl.start(taskID: e.taskID)
        precondition(!FocusEngine.shared.isActive && store.runningEntries.count == 1)
        print("PASS disabled Focus starts plain timer")
        try TeamRegression.run()
        try TeamSpaceRegression.run(root: root)
    }

    private static func alarmSounds() throws {
        func decode(_ json: String) throws -> FocusSettings { try JSONDecoder().decode(FocusSettings.self, from: Data(json.utf8)) }
        let old = try decode(#"{"alarmSound":"Glass","alarmVolume":0.8}"#)
        precondition(old.alarmSound == "Glass" && old.alarmVolume == 1 && old.alarmSeconds == 2)
        let chosen = try decode(#"{"alarmSound":"Hero","alarmVolume":0.4}"#)
        precondition(chosen.alarmSound == "Hero" && chosen.alarmVolume == 0.4)
        var f = FocusSettings()
        f.alarmVolume = 0.8
        f.alarmSeconds = 7
        let again = try JSONDecoder().decode(FocusSettings.self, from: JSONEncoder().encode(f))
        precondition(again == f)
        print("PASS older alarm settings load, and later changes stay")

        f = FocusSettings()
        // Two seconds of Glass (1.65 s), every half second: strikes at 0, 0.5, 1 and 1.5, silent at 2.
        let short = AlarmPlan(soundLength: 1.65, settings: f)
        precondition(short.strikes == 4 && short.interval == 0.5 && short.end == 2)
        for seconds in [1, 2, 7, 60] {
            for interval in FocusSettings.alarmIntervals {
                for length in [0.2, 1.65, 2.9, 3.1, 200] {
                    f.alarmSeconds = seconds
                    f.alarmInterval = interval
                    let p = AlarmPlan(soundLength: length, settings: f)
                    precondition(p.end == TimeInterval(seconds) && p.strikes >= 1 && TimeInterval(p.strikes - 1) * p.interval < p.end)
                }
            }
        }
        f.alarmSeconds = 1
        f.alarmInterval = 2
        precondition(AlarmPlan(soundLength: 1.5, settings: f).strikes == 1)
        f.alarmSeconds = 30
        f.alarmInterval = 0.5
        let song = AlarmPlan(soundLength: 12, settings: f)
        precondition(song.strikes == 3 && song.interval == 12 && song.end == 30)
        f.alarmUntilStopped = true
        let longest = AlarmPlan(soundLength: 1.65, settings: f)
        precondition(longest.strikes == 1200 && longest.end == 600)
        // The real alarm, muted: Glass for one second used to end after about 2.15 s.
        f = FocusSettings()
        f.alarmVolume = 0
        f.alarmSeconds = 1
        let started = Date()
        FocusAlarm.shared.preview(f)
        precondition(FocusAlarm.shared.isRinging)
        while FocusAlarm.shared.isRinging, Date().timeIntervalSince(started) < 5 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let rang = Date().timeIntervalSince(started)
        precondition(rang >= 0.95 && rang < 1.8, "rang for \(rang) s")
        print("PASS alarm rings at the chosen pace and stops at the chosen time")

        f = FocusSettings()
        for name in AlarmSounds.system {
            f.alarmSound = name
            precondition(NSSound(named: NSSound.Name(name)) != nil && AlarmSounds.load(f)?.copy() is NSSound, name)
        }
        f.alarmSound = AlarmSounds.custom
        f.alarmCustomFile = "gone.mp3"
        precondition(AlarmSounds.load(f) != nil)
        print("PASS alarm sounds load, and a missing one falls back")

        let fm = FileManager.default
        let macSounds = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)
        let folder = AlarmSounds.customFolder
        // Files in the folder that TimeCraft did not put there.
        try fm.createDirectory(at: folder.appendingPathComponent("unrelated"), withIntermediateDirectories: true)
        let note = folder.appendingPathComponent("unrelated/keep.txt")
        try Data("keep".utf8).write(to: note)
        let theirs = folder.appendingPathComponent("Ping.aiff")
        try Data("not ours".utf8).write(to: theirs)
        func names() throws -> Set<String> { Set(try fm.contentsOfDirectory(atPath: folder.path)) }

        let first = try AlarmSounds.install(macSounds.appendingPathComponent("Hero.aiff"), replacing: nil)
        precondition(first == "Hero.aiff")
        let own = try AlarmSounds.install(macSounds.appendingPathComponent("Ping.aiff"), replacing: first)
        precondition(own == "Ping 2.aiff")
        let afterReplace = try names()
        precondition(afterReplace == ["unrelated", "Ping.aiff", "Ping 2.aiff"])
        // Choosing TimeCraft's own copy again must not lose it.
        let same = try AlarmSounds.install(AlarmSounds.customURL(own)!, replacing: own)
        let afterSame = try names()
        precondition(same == own && afterSame == afterReplace)
        let keptNote = try Data(contentsOf: note), keptTheirs = try Data(contentsOf: theirs)
        precondition(keptNote == Data("keep".utf8) && keptTheirs == Data("not ours".utf8))
        precondition(AlarmSounds.customURL("unrelated") == nil)
        let text = AppPaths.supportFolder.appendingPathComponent("not-audio.mp3")
        try Data("hello".utf8).write(to: text)
        do { _ = try AlarmSounds.install(text, replacing: own); fatalError() } catch is AlarmSounds.FileError {}
        precondition(AlarmSounds.customURL(own) != nil && AlarmSounds.customURL("../data.json") == nil)
        print("PASS own alarm sound is copied and replaced, and other files are left alone")
    }
}
