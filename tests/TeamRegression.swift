import Foundation
import CryptoKit

/// Team Space checks: signatures, permissions, the deterministic fold, and that team records never
/// reach data.json or the personal sync folder.
enum TeamRegression {
    struct Dev {
        let id = UUID().uuidString.lowercased()
        let key = TeamCrypto.newKey()
        var pub: String { TeamCrypto.publicKeyString(key) }
        var seq = 0
        var out: [String] = []
    }

    static let enc: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static func line<T: Encodable>(_ dev: inout Dev, _ member: UUID?, _ kind: String, _ id: String, _ t: Double, _ rec: T?) -> TeamLine {
        var f: [String: Any] = ["d": dev.id, "k": kind, "id": id, "t": t]
        if let member { f["m"] = member.uuidString.lowercased() }
        if let rec { f["rec"] = try! JSONSerialization.jsonObject(with: enc.encode(rec)) } else { f["del"] = true }
        let payload = TeamCrypto.payload(f)!
        let env = TeamCrypto.envelope(payload, key: dev.key)!
        dev.out.append(env)
        let opened = TeamCrypto.open(Data(env.utf8))!
        precondition(TeamCrypto.verify(opened.payload, signature: opened.sig, key: dev.pub))
        dev.seq += 1
        return TeamLine(fields: opened.fields, device: dev.id, key: dev.pub, seq: dev.seq)!
    }

    static func del(_ dev: inout Dev, _ member: UUID?, _ kind: String, _ id: String, _ t: Double) -> TeamLine {
        line(&dev, member, kind, id, t, Optional<Client>.none)
    }

    static func lid(_ u: UUID) -> String { u.uuidString.lowercased() }

    /// Writes the scenario as a real team folder, reads it back like the app does, and checks the other
    /// app's fixture (Windows writes shared/fixtures/team-windows) gives the summary it recorded.
    static func fixture(g: String, teamID: UUID, devices: [Dev], folded: TeamState) throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEAM_FIXTURE_OUT"] ?? NSTemporaryDirectory() + "tc-team-" + UUID().uuidString)
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir.appendingPathComponent("log"), withIntermediateDirectories: true)
        try Data((g + "\n").utf8).write(to: dir.appendingPathComponent("team.json"))
        for d in devices where !d.out.isEmpty {
            let h = TeamCrypto.payload(["app": "TimeCraft", "hdr": "team1", "d": d.id, "key": d.pub, "n": "Device", "team": teamID.uuidString.lowercased()])!
            var text = TeamCrypto.envelope(h, key: d.key)! + "\n" + d.out.joined(separator: "\n") + "\n"
            if d.id == devices[1].id {
                // One line whose payload was changed after signing.
                let forged = d.out[0].replacingOccurrences(of: "draft", with: "DRAFT")
                precondition(forged != d.out[0])
                text += forged + "\n"
            }
            try Data(text.utf8).write(to: dir.appendingPathComponent("log/\(d.id).jsonl"))
        }
        // A file whose header names another device: ignored as a whole.
        let thief = devices[1]
        let h = TeamCrypto.payload(["app": "TimeCraft", "hdr": "team1", "d": thief.id, "key": thief.pub, "n": "x", "team": teamID.uuidString.lowercased()])!
        try Data((TeamCrypto.envelope(h, key: thief.key)! + "\n" + thief.out[0] + "\n").utf8)
            .write(to: dir.appendingPathComponent("log/\(UUID().uuidString.lowercased()).jsonl"))
        guard let r = TeamFolderReader.read(dir) else { fatalError("fixture unreadable") }
        precondition(r.bad == 2, "bad lines \(r.bad)")
        let s = TeamFold.fold(genesis: r.genesis, lines: r.lines)
        let summary = TeamFolderReader.summary(s, bad: r.bad)
        precondition(NSDictionary(dictionary: summary).isEqual(to: TeamFolderReader.summary(folded, bad: 2)))
        let json = try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
        try json.write(to: dir.appendingPathComponent("expected.json"))
        print("PASS team folder written and read back (\(r.lines.count) lines, 2 bad)")

        let windows = URL(fileURLWithPath: "shared/fixtures/team-windows")
        if fm.fileExists(atPath: windows.appendingPathComponent("team.json").path) {
            guard let w = TeamFolderReader.read(windows) else { fatalError("Windows team fixture unreadable") }
            let mine = TeamFolderReader.summary(TeamFold.fold(genesis: w.genesis, lines: w.lines), bad: w.bad)
            let theirs = try JSONSerialization.jsonObject(with: Data(contentsOf: windows.appendingPathComponent("expected.json"))) as! [String: Any]
            if !NSDictionary(dictionary: mine).isEqual(to: theirs) {
                let a = String(decoding: try JSONSerialization.data(withJSONObject: mine, options: [.sortedKeys, .prettyPrinted]), as: UTF8.self)
                fatalError("Windows team fixture gives a different state on the Mac:\n" + a)
            }
            print("PASS Windows team fixture gives the same state on the Mac")
        }
    }

    static func run() throws {
        // Signatures
        let k = TeamCrypto.newKey()
        let p = "{\"a\":1}"
        let sig = TeamCrypto.sign(p, with: k)!
        precondition(TeamCrypto.verify(p, signature: sig, key: TeamCrypto.publicKeyString(k)))
        precondition(!TeamCrypto.verify("{\"a\":2}", signature: sig, key: TeamCrypto.publicKeyString(k)))
        precondition(!TeamCrypto.verify(p, signature: sig, key: TeamCrypto.publicKeyString(TeamCrypto.newKey())))
        print("PASS team signatures verify and reject changes")

        var owner = Dev(), nokDev = Dev(), artDev = Dev(), stranger = Dev(), nokPhone = Dev()
        let ownerID = UUID(), nokID = UUID(), artID = UUID()
        let g = TeamGenesis(teamID: UUID(), name: "Studio", ownerID: ownerID, ownerName: "Owner", ownerDevice: owner.id,
                            ownerDeviceName: "Mac", key: owner.pub, created: 1)
        let gText = g.encoded(signedWith: owner.key)!
        precondition(TeamGenesis.parse(Data(gText.utf8)) == g)
        precondition(TeamGenesis.parse(Data(gText.replacingOccurrences(of: "Studio", with: "Evil").utf8)) == nil)
        print("PASS team.json is self-signed")

        let project = Project(name: "Website")
        let other = Project(name: "Logo")
        var task = TaskItem(projectID: project.id, name: "Wireframes")
        task.createdAt = Date(timeIntervalSince1970: 0)
        let designer = TeamRole(name: "Designer")
        var nok = TeamMember(id: nokID, name: "Nok")
        nok.level = .member
        var art = TeamMember(id: artID, name: "Art")
        art.level = .admin

        var lines: [TeamLine] = []
        lines.append(line(&owner, ownerID, "project", lid(project.id), 10, project))
        lines.append(line(&owner, ownerID, "project", lid(other.id), 10.5, other))
        lines.append(line(&owner, ownerID, "role", lid(designer.id), 11, designer))
        lines.append(line(&owner, ownerID, "task", lid(task.id), 12, task))
        lines.append(line(&owner, ownerID, "member", lid(nokID), 13, nok))
        lines.append(line(&owner, ownerID, "device", nokDev.id, 14, TeamDevice(id: nokDev.id, memberID: nokID, key: nokDev.pub, name: "Nok's Mac")))
        lines.append(line(&owner, ownerID, "assign", TeamAssign.key(project.id, nokID), 15,
                          TeamAssign(projectID: project.id, memberID: nokID, access: .contributor, roleID: designer.id)))
        // Art is made admin at t=100 by the owner, but Art's Mac clock is behind: Art approves a device at t=50.
        lines.append(line(&owner, ownerID, "member", lid(artID), 100, art))
        lines.append(line(&owner, ownerID, "device", artDev.id, 101, TeamDevice(id: artDev.id, memberID: artID, key: artDev.pub, name: "Art's Mac")))
        var mint = TeamMember(id: UUID(), name: "Mint")
        mint.level = .viewer
        var mintDev = Dev()
        lines.append(line(&artDev, artID, "member", lid(mint.id), 49, mint))
        lines.append(line(&artDev, artID, "device", mintDev.id, 50, TeamDevice(id: mintDev.id, memberID: mint.id, key: mintDev.pub, name: "Mint")))

        var entry = TimeEntry(taskID: task.id, start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 4600), note: "draft")
        entry.memberID = nokID
        entry.roleID = designer.id
        entry.diary = "private"
        lines.append(line(&nokDev, nokID, "entry", lid(entry.id), 200, entry))
        // Nok forges an entry in the owner's name, edits the project, and signs as a device nobody approved.
        var forged = TimeEntry(taskID: task.id, start: Date(timeIntervalSince1970: 1000), end: Date(timeIntervalSince1970: 90000))
        forged.memberID = ownerID
        lines.append(line(&nokDev, nokID, "entry", lid(forged.id), 201, forged))
        var renamed = project
        renamed.name = "Hacked"
        lines.append(line(&nokDev, nokID, "project", lid(project.id), 202, renamed))
        var strangerEntry = entry
        strangerEntry.id = UUID()
        lines.append(line(&stranger, nokID, "entry", lid(strangerEntry.id), 203, strangerEntry))
        // An owner entry; Nok tries to take it over with an older clock and to delete it.
        var ownerEntry = TimeEntry(taskID: task.id, start: Date(timeIntervalSince1970: 2000), end: Date(timeIntervalSince1970: 2600))
        ownerEntry.memberID = ownerID
        lines.append(line(&owner, ownerID, "entry", lid(ownerEntry.id), 300, ownerEntry))
        var takeover = ownerEntry
        takeover.memberID = nokID
        takeover.end = Date(timeIntervalSince1970: 99999)
        lines.append(line(&nokDev, nokID, "entry", lid(ownerEntry.id), 5, takeover))
        lines.append(del(&nokDev, nokID, "entry", lid(ownerEntry.id), 400))
        // Nok logs time on a project they are not on.
        let otherTask = TaskItem(projectID: other.id, name: "Icons")
        lines.append(line(&owner, ownerID, "task", lid(otherTask.id), 16, otherTask))
        var offProject = TimeEntry(taskID: otherTask.id, start: Date(timeIntervalSince1970: 5000), end: Date(timeIntervalSince1970: 5600))
        offProject.memberID = nokID
        lines.append(line(&nokDev, nokID, "entry", lid(offProject.id), 210, offProject))
        // Nok adds a phone with its consent proof, and tries to claim a device that never agreed.
        var phone = TeamDevice(id: nokPhone.id, memberID: nokID, key: nokPhone.pub, name: "Phone")
        phone.proof = TeamCrypto.sign(TeamDevice.proofText(team: g.teamID, member: nokID, device: nokPhone.id), with: nokPhone.key)
        lines.append(line(&nokDev, nokID, "device", nokPhone.id, 220, phone))
        let victim = Dev()
        lines.append(line(&nokDev, nokID, "device", victim.id, 221, TeamDevice(id: victim.id, memberID: nokID, key: victim.pub, name: "Not mine")))

        let s = TeamFold.fold(genesis: g, lines: lines)
        try fixture(g: gText, teamID: g.teamID, devices: [owner, nokDev, artDev, stranger, mintDev], folded: s)
        precondition(s.projects[project.id]?.name == "Website" && s.projects[project.id]?.teamID == g.teamID)
        precondition(s.entries[TeamState.entryKey(entry.id, nokID)]?.diary == "")
        precondition(s.entries[TeamState.entryKey(entry.id, nokID)]?.roleID == designer.id)
        precondition(s.entries.values.allSatisfy { $0.id != forged.id && $0.id != strangerEntry.id && $0.id != offProject.id })
        precondition(s.entries[TeamState.entryKey(ownerEntry.id, ownerID)]?.end == ownerEntry.end)
        precondition(s.entries[TeamState.entryKey(ownerEntry.id, nokID)] == nil, "Nok's deletion removes only Nok's own copy")
        print("PASS team rejects forged, unapproved, off-project and taken-over entries")
        precondition(s.members[mint.id]?.level == .viewer && s.devices[mintDev.id]?.memberID == mint.id)
        print("PASS team accepts an admin's approval signed with a slow clock")
        precondition(s.devices[nokPhone.id]?.memberID == nokID && s.devices[victim.id] == nil)
        print("PASS team device self-approval needs the new device's consent")
        precondition(s.access(nokID, project: project.id) == .contributor && s.access(nokID, project: other.id) == nil)
        precondition(s.access(artID, project: other.id) == .manager)

        // Determinism: any order of the same lines gives the same state.
        for _ in 0..<5 {
            let t = TeamFold.fold(genesis: g, lines: lines.shuffled())
            precondition(t.entries.keys.sorted() == s.entries.keys.sorted() && t.members.keys.sorted { $0.uuidString < $1.uuidString } == s.members.keys.sorted { $0.uuidString < $1.uuidString })
            precondition(t.devices.keys.sorted() == s.devices.keys.sorted() && t.rejected.count == s.rejected.count)
        }
        print("PASS team fold does not depend on line order")

        // Managers: may add contributors, not managers; contributors may not assign.
        var more = lines
        more.append(line(&owner, ownerID, "assign", TeamAssign.key(other.id, nokID), 500, TeamAssign(projectID: other.id, memberID: nokID, access: .manager, roleID: nil)))
        let mintAssign = TeamAssign(projectID: other.id, memberID: mint.id, access: .contributor, roleID: nil)
        more.append(line(&nokDev, nokID, "assign", mintAssign.id, 501, mintAssign))
        let mintMgr = TeamAssign(projectID: other.id, memberID: mint.id, access: .manager, roleID: nil)
        more.append(line(&nokDev, nokID, "assign", mintMgr.id, 502, mintMgr))
        let selfOnWebsite = TeamAssign(projectID: project.id, memberID: nokID, access: .manager, roleID: nil)
        more.append(line(&nokDev, nokID, "assign", selfOnWebsite.id, 503, selfOnWebsite))
        let m2 = TeamFold.fold(genesis: g, lines: more)
        precondition(m2.assigns[mintAssign.id]?.access == .contributor)
        precondition(m2.access(nokID, project: project.id) == .contributor)
        // A manager adds tasks; a viewer cannot log time.
        let mgrTask = TaskItem(projectID: other.id, name: "Review")
        more.append(line(&nokDev, nokID, "task", lid(mgrTask.id), 600, mgrTask))
        var viewerEntry = TimeEntry(taskID: mgrTask.id, start: Date(timeIntervalSince1970: 7000), end: Date(timeIntervalSince1970: 7600))
        viewerEntry.memberID = mint.id
        more.append(line(&mintDev, mint.id, "entry", lid(viewerEntry.id), 601, viewerEntry))
        let m3 = TeamFold.fold(genesis: g, lines: more)
        precondition(m3.tasks[mgrTask.id] != nil && m3.entries.values.allSatisfy { $0.id != viewerEntry.id })
        print("PASS team project managers, contributors and viewers")

        // Removal: lines after it are refused, earlier time stays. Admins cannot touch the owner.
        var removed = nok
        removed.level = .removed
        var later = lines
        later.append(line(&owner, ownerID, "member", lid(nokID), 1000, removed))
        var afterRemoval = entry
        afterRemoval.id = UUID()
        later.append(line(&nokDev, nokID, "entry", lid(afterRemoval.id), 1001, afterRemoval))
        var demoteOwner = TeamMember(id: ownerID, name: "Owner")
        demoteOwner.level = .viewer
        later.append(line(&artDev, artID, "member", lid(ownerID), 1002, demoteOwner))
        let r = TeamFold.fold(genesis: g, lines: later)
        precondition(r.entries[TeamState.entryKey(entry.id, nokID)] != nil && r.entries[TeamState.entryKey(afterRemoval.id, nokID)] == nil)
        precondition(r.members[ownerID]?.level == .owner)
        print("PASS team removal keeps earlier time, refuses later, owner stays owner")

        // Lock period.
        var lockSettings = TeamSettings(name: "Studio")
        lockSettings.lockDays = 7
        var locked = lines
        locked.append(line(&owner, ownerID, "team", lid(g.teamID), 700, lockSettings))
        var edit = entry
        edit.note = "changed much later"
        locked.append(line(&nokDev, nokID, "entry", lid(entry.id), 1000 + 30 * 86400, edit))
        let lk = TeamFold.fold(genesis: g, lines: locked)
        precondition(lk.entries[TeamState.entryKey(entry.id, nokID)]?.note == "draft")
        print("PASS team lock period")

        // Visibility.
        var hidden = TeamSettings(name: "Studio")
        hidden.membersSeeAll = false
        var vis = lines
        vis.append(line(&owner, ownerID, "team", lid(g.teamID), 700, hidden))
        let v = TeamFold.fold(genesis: g, lines: vis)
        precondition(v.visibleEntries(for: nokID).allSatisfy { $0.memberID == nokID })
        precondition(v.visibleEntries(for: ownerID).count == v.entries.count)
        print("PASS team visibility setting")

        // Contributors add tasks only when the team allows it, and never change existing ones.
        var byNok = TaskItem(projectID: project.id, name: "Site visit")
        byNok.createdAt = Date(timeIntervalSince1970: 0)
        var renamedTask = task
        renamedTask.name = "Renamed by Nok"
        var tasksOff = lines
        tasksOff.append(line(&nokDev, nokID, "task", lid(byNok.id), 710, byNok))
        precondition(TeamFold.fold(genesis: g, lines: tasksOff).tasks[byNok.id] == nil)
        var allow = TeamSettings(name: "Studio")
        allow.contributorsAddTasks = true
        var tasksOn = lines
        tasksOn.append(line(&owner, ownerID, "team", lid(g.teamID), 700, allow))
        tasksOn.append(line(&nokDev, nokID, "task", lid(byNok.id), 710, byNok))
        tasksOn.append(line(&nokDev, nokID, "task", lid(task.id), 711, renamedTask))
        let viewerTask = TaskItem(projectID: project.id, name: "Viewer's task")
        tasksOn.append(line(&mintDev, mint.id, "task", lid(viewerTask.id), 712, viewerTask))
        let ta = TeamFold.fold(genesis: g, lines: tasksOn)
        precondition(ta.tasks[byNok.id]?.name == "Site visit" && ta.tasks[task.id]?.name == "Wireframes" && ta.tasks[viewerTask.id] == nil)
        print("PASS team contributors add tasks only when allowed")

        // Taking access away stops new work and keeps what was done before (judged when it was signed).
        var hist = tasksOn
        hist.append(line(&nokDev, nokID, "entry", lid(entry.id), 715, entry))
        hist.append(line(&owner, ownerID, "team", lid(g.teamID), 800, TeamSettings(name: "Studio")))   // setting off again
        let lateTask = TaskItem(projectID: project.id, name: "Too late")
        hist.append(line(&nokDev, nokID, "task", lid(lateTask.id), 810, lateTask))
        var hs = TeamFold.fold(genesis: g, lines: hist)
        precondition(hs.tasks[byNok.id] != nil && hs.tasks[lateTask.id] == nil, "a task added while allowed stays")
        hist.append(del(&owner, ownerID, "assign", TeamAssign.key(project.id, nokID), 900))      // off the project
        var lateEntry = entry
        lateEntry.id = UUID()
        hist.append(line(&nokDev, nokID, "entry", lid(lateEntry.id), 901, lateEntry))
        hs = TeamFold.fold(genesis: g, lines: hist)
        precondition(hs.entries[TeamState.entryKey(entry.id, nokID)] != nil, "time logged while on the project stays")
        precondition(hs.entries[TeamState.entryKey(lateEntry.id, nokID)] == nil && hs.tasks[byNok.id] != nil)
        var nokViewer = nok
        nokViewer.level = .viewer
        var demoted = tasksOn
        demoted.append(line(&owner, ownerID, "member", lid(nokID), 900, nokViewer))
        precondition(TeamFold.fold(genesis: g, lines: demoted).entries[TeamState.entryKey(entry.id, nokID)] != nil, "a viewer keeps earlier time")
        print("PASS team access taken away keeps earlier tasks and time")

        // Shared work: a contributor logs it; viewers cannot; only the organizer (or an admin) changes it.
        let work = TeamSharedWork(taskID: task.id, start: Date(timeIntervalSince1970: 9000), end: Date(timeIntervalSince1970: 12600),
                                  note: "Event setup", organizer: nokID, attendees: [nokID, ownerID])
        var sw = lines
        sw.append(line(&nokDev, nokID, "shared", lid(work.id), 720, work))
        var hijack = work
        hijack.organizer = artID
        hijack.note = "changed by Art's device as organizer"
        sw.append(line(&artDev, artID, "shared", lid(work.id), 721, hijack))
        let byViewer = TeamSharedWork(taskID: task.id, start: Date(timeIntervalSince1970: 9000), end: Date(timeIntervalSince1970: 9600),
                                      note: "", organizer: mint.id, attendees: [mint.id])
        sw.append(line(&mintDev, mint.id, "shared", lid(byViewer.id), 722, byViewer))
        // Only managers log for others without taking part.
        let forOthers = TeamSharedWork(taskID: task.id, start: Date(timeIntervalSince1970: 9000), end: Date(timeIntervalSince1970: 9600),
                                       note: "", organizer: nokID, attendees: [ownerID])
        sw.append(line(&nokDev, nokID, "shared", lid(forOthers.id), 723, forOthers))
        let byOwnerForNok = TeamSharedWork(taskID: task.id, start: Date(timeIntervalSince1970: 9000), end: Date(timeIntervalSince1970: 9600),
                                           note: "Government office", organizer: ownerID, attendees: [nokID])
        sw.append(line(&owner, ownerID, "shared", lid(byOwnerForNok.id), 724, byOwnerForNok))
        let swState = TeamFold.fold(genesis: g, lines: sw)
        precondition(swState.sharedWork[work.id]?.note == "Event setup" && swState.sharedWork[byViewer.id] == nil)
        precondition(swState.sharedWork[forOthers.id] == nil && swState.sharedWork[byOwnerForNok.id] != nil)
        precondition(TeamSharedWork.entryID(work: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
                                            member: UUID(uuidString: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee")!)
                     == UUID(uuidString: "dbcda4db-6281-4550-a731-b2d6df13dbc9")!, "the same id as Windows")
        print("PASS team shared work rules and entry id")

        // A late attendee still gets shared work accepted before a lock; later edits are locked.
        var late = sw
        var lock7 = TeamSettings(name: "Studio")
        lock7.lockDays = 7
        late.append(line(&owner, ownerID, "team", lid(g.teamID), 800, lock7))
        let lateT = 12600 + 30 * 86400.0
        var nokCopy = TimeEntry(id: TeamSharedWork.entryID(work: work.id, member: nokID), taskID: task.id, start: work.start, end: work.end, note: work.note)
        nokCopy.memberID = nokID
        late.append(line(&nokDev, nokID, "entry", lid(nokCopy.id), lateT, nokCopy))
        var unrelated = nokCopy
        unrelated.id = UUID()
        late.append(line(&nokDev, nokID, "entry", lid(unrelated.id), lateT + 1, unrelated))
        var lt = TeamFold.fold(genesis: g, lines: late)
        precondition(lt.entries[TeamState.entryKey(nokCopy.id, nokID)] != nil, "the late attendee gets the shared time")
        precondition(lt.entries[TeamState.entryKey(unrelated.id, nokID)] == nil, "other old entries stay locked")
        var edited = nokCopy
        edited.note = "changed after the lock"
        late.append(line(&nokDev, nokID, "entry", lid(nokCopy.id), lateT + 2, edited))
        lt = TeamFold.fold(genesis: g, lines: late)
        precondition(lt.entries[TeamState.entryKey(nokCopy.id, nokID)]?.note == work.note, "edits after the lock are refused")
        print("PASS team late attendee keeps shared time accepted before a lock")

        // Team records stay out of data.json and the personal sync.
        var d = AppData()
        var tp = Project(name: "Team project")
        tp.teamID = g.teamID
        let tt = TaskItem(projectID: tp.id, name: "Team task")
        let pp = Project(name: "Personal")
        let pt = TaskItem(projectID: pp.id, name: "Mine")
        d.projects = [tp, pp]
        d.tasks = [tt, pt]
        d.entries = [TimeEntry(taskID: tt.id, start: Date(), end: Date()), TimeEntry(taskID: pt.id, start: Date(), end: Date())]
        let personal = Store.personal(d)
        precondition(personal.projects.map(\.id) == [pp.id] && personal.tasks.map(\.id) == [pt.id] && personal.entries.count == 1)
        let slice = Store.teamSlice(d, team: g.teamID)
        precondition(slice.projects.map(\.id) == [tp.id] && slice.entries.count == 1)
        let merged = Store.merge(slice, into: personal)
        precondition(merged.projects.count == 2 && merged.entries.count == 2)
        let json = String(decoding: try Store.encoder.encode(personal), as: UTF8.self)
        precondition(!json.contains("teamID") && !json.contains("memberID"))
        print("PASS team records are kept out of data.json")
    }
}
