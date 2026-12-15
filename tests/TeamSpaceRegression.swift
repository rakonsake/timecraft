import Foundation

/// Team spaces end to end, in the test support folder: the failure cases from the PR #6 review.
enum TeamSpaceRegression {
    static func run(root: URL) throws {
        let fm = FileManager.default
        let store = Store.shared
        let teams = TeamManager.shared
        store.stopAll(prompt: false)

        func folderState(_ space: TeamSpace) -> (dels: Int, state: TeamState) {
            let r = TeamFolderReader.read(space.folderURL)!
            return (r.lines.filter(\.del).count, TeamFold.fold(genesis: r.genesis, lines: r.lines))
        }
        func newTeam(_ name: String) throws -> (TeamSpace, Project, TaskItem, TimeEntry, TeamRole) {
            let space = try TeamSpace.create(name: name, myName: "Owner", picked: root.appendingPathComponent("cloud-" + name))
            teams.add(space)
            let role = TeamRole(name: "Designer", hourlyRate: 600)
            space.save(role: role)
            let p = Project(name: name + " project")
            let t = TaskItem(projectID: p.id, name: "Design")
            var e = TimeEntry(taskID: t.id, start: Date().addingTimeInterval(-7200), end: Date().addingTimeInterval(-3600), note: "before")
            e.diary = "private-" + name
            e.roleID = role.id
            store.data.projects.append(p)
            store.data.tasks.append(t)
            store.data.entries.append(e)
            store.saveNow()
            try space.share(projectID: p.id)
            precondition(store.project(p.id)?.teamID == space.id && folderState(space).state.entries.count == 1)
            return (space, p, t, e, role)
        }
        /// What a restart does to the app's data when this team's copy is not loaded.
        func dropTeamRecords(_ space: TeamSpace) {
            var d = store.data
            let pids = Set(d.projects.filter { $0.teamID == space.id }.map(\.id))
            let tids = Set(d.tasks.filter { pids.contains($0.projectID) }.map(\.id))
            d.projects.removeAll { pids.contains($0.id) }
            d.tasks.removeAll { tids.contains($0.id) }
            d.entries.removeAll { tids.contains($0.taskID) }
            store.data = d
            store.saveNow()
        }

        // 1. An unreadable or missing local copy is rebuilt from the folder; nothing is deleted.
        for broken in ["corrupt", "missing", "empty-object", "empty-lists"] {
            let (space, p, _, e, _) = try newTeam(broken)
            let mine = space.dir.appendingPathComponent("mine.json")
            precondition(fm.fileExists(atPath: mine.path))
            if broken != "missing" {
                let text = ["corrupt": "broken", "empty-object": "{}", "empty-lists": #"{"projects":[],"tasks":[],"entries":[]}"#][broken]!
                try Data(text.utf8).write(to: mine)
                _ = TeamManager.localSlices()   // what the next launch does
                precondition(space.needsRecovery && !fm.fileExists(atPath: mine.path))
            } else {
                try fm.removeItem(at: mine)
                precondition(space.needsRecovery)
            }
            dropTeamRecords(space)
            precondition(space.needsRecovery, "an unrelated save must not hide the damage")
            precondition(space.syncNow())
            let after = folderState(space)
            precondition(after.dels == 0 && after.state.projects[p.id] != nil && after.state.entries.count == 1)
            precondition(store.project(p.id) != nil && store.entry(e.id)?.note == "before")
            precondition(!space.needsRecovery && fm.fileExists(atPath: mine.path))
            precondition(space.lastError?.contains("rebuilt") == true)
            precondition(space.syncNow() && space.recoveryNotice?.contains("rebuilt") == true, "the notice stays after a follow-up sync")
        }
        print("PASS team: unreadable or missing local copy is rebuilt, sends no deletions")

        // 2. A change that cannot be written stays here and is sent later.
        do {
            let (space, _, _, e, _) = try newTeam("unwritable")
            let log = space.folderURL.appendingPathComponent("log").appendingPathComponent(space.local.deviceID + ".jsonl")
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: log.path)
            store.data.entries[store.data.entries.firstIndex { $0.id == e.id }!].note = "after"
            store.saveNow()
            precondition(!space.syncNow() && space.lastPushFailed)
            precondition(store.entry(e.id)?.note == "after", "the unsent edit must stay")
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
            precondition(space.syncNow())
            precondition(store.entry(e.id)?.note == "after" && folderState(space).state.entries.values.first?.note == "after")
        }
        print("PASS team: an edit that could not be written is kept and sent later")

        // 3. A move into the team that cannot be written leaves the project personal.
        do {
            let space = try TeamSpace.create(name: "move", myName: "Owner", picked: root.appendingPathComponent("cloud-move"))
            teams.add(space)
            let p = Project(name: "Move me")
            let t = TaskItem(projectID: p.id, name: "Work")
            let e = TimeEntry(taskID: t.id, start: Date().addingTimeInterval(-600), end: Date())
            store.data.projects.append(p); store.data.tasks.append(t); store.data.entries.append(e)
            store.saveNow()
            let log = space.folderURL.appendingPathComponent("log"), parked = space.folderURL.appendingPathComponent("parked")
            try fm.moveItem(at: log, to: parked)
            try Data([1]).write(to: log)
            var failed = false
            do { try space.share(projectID: p.id) } catch { failed = true }
            precondition(failed && store.project(p.id)?.teamID == nil && store.entry(e.id) != nil)
            try fm.removeItem(at: log)
            try fm.moveItem(at: parked, to: log)
            try space.share(projectID: p.id)
            let st = folderState(space).state
            precondition(store.project(p.id)?.teamID == space.id && st.projects[p.id] != nil && st.entries.count == 1)
            precondition(store.data.projects.filter { $0.id == p.id }.count == 1)
        }
        print("PASS team: a failed move keeps the project personal; a retry moves it once")

        // 4 + rate. Leaving while timing stops the team timer first; kept hours keep their value.
        do {
            let (space, p, t, e, _) = try newTeam("leave")
            store.start(taskID: t.id, at: Date().addingTimeInterval(-60))
            store.saveNow()
            precondition(space.syncNow() && folderState(space).state.entries.values.contains { $0.isRunning })
            try teams.leave(space, keepMine: true)
            precondition(!folderState(space).state.entries.values.contains { $0.isRunning }, "the team timer must stop")
            precondition(folderState(space).dels == 0)
            precondition(store.project(p.id) == nil && !teams.spaces.contains { $0.id == space.id })
            // The team folder keeps whole seconds, so match the start to the second.
            let kept = store.data.entries.first { $0.note == "before" && abs($0.start.timeIntervalSince(e.start)) < 1 && $0.memberID == nil }!
            precondition(abs(store.amount(kept) - 600) < 0.01, "an hour at the Designer rate is still worth 600")
        }
        print("PASS team: leaving stops and sends a running timer; kept hours keep their rate")

        // 5. Team totals split an entry across midnight between the two days.
        do {
            let (space, _, _, e, _) = try newTeam("midnight")
            let midnight = Calendar.current.startOfDay(for: Date())
            let j = store.data.entries.firstIndex { $0.id == e.id }!
            store.data.entries[j].start = midnight.addingTimeInterval(-1800)
            store.data.entries[j].end = midnight.addingTimeInterval(1800)
            store.saveNow()
            precondition(space.syncNow())
            let s = space.state!
            let entry = s.entries.values.first!
            let now = midnight.addingTimeInterval(4 * 3600)
            var seconds = 0.0, amount = 0.0
            for offset in [-1, 0] {
                let day = Calendar.current.dateInterval(of: .day, for: midnight.addingTimeInterval(Double(offset) * 86400 + 60))!
                let part = teamDuration(entry, s, now: now, in: day)
                precondition(abs(part - 1800) < 0.001)
                seconds += part
                amount += teamAmount(entry, s, now: now, in: day)
            }
            precondition(abs(seconds - 3600) < 0.001 && abs(amount - 600) < 0.01)
            // A week that holds both halves counts it once.
            let week = DateInterval(start: midnight.addingTimeInterval(-3 * 86400), duration: 7 * 86400)
            precondition(abs(teamDuration(entry, s, now: now, in: week) - 3600) < 0.001)
        }
        print("PASS team: an entry across midnight is counted once across days")

        // Shared work becomes this person's own entry once; deleting it does not bring it back.
        do {
            let (space, _, t, _, _) = try newTeam("shared")
            let other = UUID()
            let start = Date().addingTimeInterval(-3 * 3600)
            try space.logSharedWork(taskID: t.id, start: start, end: start.addingTimeInterval(1800), note: "Site visit", people: [other])
            let w = space.state!.sharedWork.values.first!
            precondition(w.attendees == [space.me!] && w.organizer == space.me, "someone not on the project is left out")
            let eid = TeamSharedWork.entryID(work: w.id, member: space.me!)
            precondition(store.entry(eid)?.note == "Site visit" && store.entry(eid)?.memberID == space.me)
            precondition(store.data.entries.filter { $0.id == eid }.count == 1)
            precondition(space.state!.entries[TeamState.entryKey(eid, space.me!)] != nil, "sent to the team")
            precondition(space.sharedAdded.isEmpty, "no notice for your own shared work")
            precondition(space.syncNow() && store.data.entries.filter { $0.id == eid }.count == 1)
            store.data.entries.removeAll { $0.id == eid }
            store.saveNow()
            precondition(space.syncNow() && store.entry(eid) == nil)
            precondition(space.syncNow() && store.entry(eid) == nil, "a deleted shared entry stays deleted")
        }
        print("PASS team: shared work is added once and stays deleted")

        // Leaving again after a failed try: the stop that could not be written is sent first.
        do {
            let (space, _, t, _, _) = try newTeam("leave-twice")
            store.start(taskID: t.id, at: Date().addingTimeInterval(-60))
            store.saveNow()
            precondition(space.syncNow())
            let log = space.folderURL.appendingPathComponent("log").appendingPathComponent(space.local.deviceID + ".jsonl")
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: log.path)
            var refused = false
            do { try teams.leave(space, keepMine: true) } catch { refused = true }
            precondition(refused && teams.spaces.contains { $0.id == space.id })
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
            try teams.leave(space, keepMine: true)
            precondition(!folderState(space).state.entries.values.contains { $0.isRunning }, "the team timer must stop on the second try")
        }
        print("PASS team: leaving again after a failed try still stops the team timer")

        // Shared work older than the lock is refused up front; nothing is announced.
        do {
            let (space, _, t, _, _) = try newTeam("locked")
            var settings = space.state!.settings
            settings.lockDays = 7
            space.save(settings: settings)
            let start = Date().addingTimeInterval(-9 * 86400)
            var refused = false
            do { try space.logSharedWork(taskID: t.id, start: start, end: start.addingTimeInterval(3600), note: "Trip", people: []) } catch { refused = true }
            precondition(refused && space.state!.sharedWork.isEmpty && space.sharedAdded.isEmpty)
            var empty = false
            do { try space.logSharedWork(taskID: t.id, start: Date().addingTimeInterval(-600), end: Date(), note: "", people: [], includeMe: false) } catch { empty = true }
            precondition(empty, "nobody to log for")
        }
        print("PASS team: shared work past the lock is refused; nobody chosen is refused")

        // Turning a lock on later keeps what was accepted before.
        do {
            let (space, _, t, _, _) = try newTeam("lock-later")
            let start = Date().addingTimeInterval(-9 * 86400)
            try space.logSharedWork(taskID: t.id, start: start, end: start.addingTimeInterval(3600), note: "Backfill", people: [])
            precondition(folderState(space).state.entries.values.contains { $0.note == "Backfill" })
            var settings = space.state!.settings
            settings.lockDays = 7
            space.save(settings: settings)
            let st = folderState(space).state
            precondition(st.entries.values.contains { $0.note == "Backfill" } && st.sharedWork.count == 1, "a lock turned on later keeps earlier time")
            precondition(store.data.entries.contains { $0.note == "Backfill" })
        }
        print("PASS team: a lock turned on later keeps time accepted before")

        // Deleting the last entry offline is a real edit: after a restart it is sent, not undone.
        do {
            let (space, _, t, e, _) = try newTeam("offline-delete")
            let log = space.folderURL.appendingPathComponent("log").appendingPathComponent(space.local.deviceID + ".jsonl")
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: log.path)
            store.data.entries.removeAll { $0.id == e.id }
            store.data.tasks[store.data.tasks.firstIndex { $0.id == t.id }!].name = "offline-edit"
            store.saveNow()
            precondition(!space.syncNow())
            _ = TeamManager.localSlices()   // what the next launch does
            precondition(!space.needsRecovery, "a copy TimeCraft wrote itself is trusted, even with no entries")
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
            precondition(space.syncNow())
            let st = folderState(space).state
            precondition(st.entries.isEmpty && st.tasks[t.id]?.name == "offline-edit")
            precondition(store.entry(e.id) == nil && store.data.tasks.first { $0.id == t.id }?.name == "offline-edit")
        }
        print("PASS team: an offline deletion of the last entry survives a restart")

        // W26: a save cut off part-way leaves the last complete copy, which is trusted.
        do {
            let (space, _, t, e, _) = try newTeam("interrupted")
            let log = space.folderURL.appendingPathComponent("log").appendingPathComponent(space.local.deviceID + ".jsonl")
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: log.path)
            let mine = space.dir.appendingPathComponent("mine.json")
            store.data.tasks[store.data.tasks.firstIndex { $0.id == t.id }!].name = "saved-A"
            store.saveNow()
            let copyA = try Data(contentsOf: mine)
            precondition(String(decoding: copyA, as: UTF8.self).contains("\"format\":2"))
            precondition(!fm.fileExists(atPath: space.dir.appendingPathComponent(TeamManager.checksumFile).path))
            store.data.entries[store.data.entries.firstIndex { $0.id == e.id }!].note = "pending-B"
            store.saveNow()
            precondition(!space.syncNow())
            try copyA.write(to: mine)          // the second write never reached its rename
            _ = TeamManager.localSlices()
            precondition(!space.needsRecovery, "the last complete copy is trusted")
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
            precondition(space.syncNow())
            precondition(folderState(space).dels == 0)
        }
        print("PASS team: an interrupted save keeps the last complete copy")

        // A copy whose records were changed after TimeCraft wrote it no longer matches its checksum.
        do {
            let (space, p, _, _, _) = try newTeam("tampered")
            let mine = space.dir.appendingPathComponent("mine.json")
            var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: mine)) as! [String: Any]
            obj["payload"] = #"{"projects":[],"tasks":[],"entries":[]}"#
            try JSONSerialization.data(withJSONObject: obj).write(to: mine)
            _ = TeamManager.localSlices()
            precondition(space.needsRecovery)
            dropTeamRecords(space)
            precondition(space.syncNow() && folderState(space).dels == 0 && store.project(p.id) != nil)
        }
        print("PASS team: a changed copy fails its checksum and is rebuilt")
    }
}
