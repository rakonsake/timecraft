import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Store helpers

/// Where an entry was recorded: personal, or one of the teams.
enum SourceFilter: Hashable {
    case all, personal
    case team(UUID)
}

extension Store {
    func matches(_ e: TimeEntry, source: SourceFilter) -> Bool {
        switch source {
        case .all: return true
        case .personal: return teamID(forTask: e.taskID) == nil
        // A team this Mac has left no longer narrows the list (its picker entry is gone too).
        case .team(let id): return TeamManager.shared.space(id) == nil || teamID(forTask: e.taskID) == id
        }
    }

    func sourceSlice(for e: TimeEntry) -> (id: String, name: String, color: Color) {
        if let team = teamID(forTask: e.taskID) {
            return (team.uuidString, TeamManager.shared.space(team)?.name ?? "Team", Color(hex: "#4338CA"))
        }
        return ("personal", "Personal", Color(hex: "#0E9F9A"))
    }

    func roleSlice(for e: TimeEntry) -> (id: String, name: String, color: Color) {
        if let team = teamID(forTask: e.taskID), let role = e.roleID.flatMap({ TeamManager.shared.space(team)?.state?.roles[$0] }) {
            return (role.id.uuidString, role.name, Color(hex: role.colorHex))
        }
        return ("none", teamID(forTask: e.taskID) == nil ? "Personal (no role)" : "No role", .gray)
    }
}

/// Rounded duration of a team entry, using the team's own tasks and projects. With `range`, only the
/// part inside it: an entry that crosses midnight (or a week or month boundary) is split between the
/// periods, and its rounding is shared between the parts in proportion, so it is counted once.
func teamDuration(_ e: TimeEntry, _ s: TeamState, now: Date, in range: DateInterval? = nil) -> TimeInterval {
    let raw = e.rawDuration(now: now)
    var total = raw
    if !e.isRunning, let t = s.tasks[e.taskID] {
        let p = s.projects[t.projectID]
        let method = t.roundingMethod ?? p?.defaultRoundingMethod ?? .none
        let minutes = t.roundingMethod != nil ? (t.roundingMinutes ?? 0) : (p?.defaultRoundingMinutes ?? 0)
        total = Rounding.apply(raw, minutes: minutes, method: method)
    }
    guard let range else { return total }
    let end = e.end ?? now
    let overlap = max(0, min(end, range.end).timeIntervalSince(max(e.start, range.start)))
    guard raw > 0 else { return 0 }
    return total * overlap / raw
}

func teamAmount(_ e: TimeEntry, _ s: TeamState, now: Date, in range: DateInterval? = nil) -> Double {
    guard let t = s.tasks[e.taskID], t.billable else { return 0 }
    let rate = s.roleRate(e) ?? t.hourlyRate ?? s.projects[t.projectID]?.defaultHourlyRate ?? 0
    return teamDuration(e, s, now: now, in: range) / 3600 * rate
}

private struct Avatar: View {
    let member: TeamMember?
    var size: CGFloat = 24
    var body: some View {
        let initials = (member?.name ?? "?").split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color(hex: member?.colorHex ?? "#64748B")))
            .accessibilityLabel(member?.name ?? "Unknown")
    }
}

// MARK: Dashboard

enum TeamPeriod: String, CaseIterable, Identifiable {
    case today = "Today", week = "This Week", month = "This Month"
    var id: String { rawValue }
    func interval(now: Date) -> DateInterval {
        let cal = Calendar.current
        switch self {
        case .today: return cal.dateInterval(of: .day, for: now)!
        case .week: return cal.dateInterval(of: .weekOfYear, for: now)!
        case .month: return cal.dateInterval(of: .month, for: now)!
        }
    }
}

enum TeamGrouping: String, CaseIterable, Identifiable {
    case member = "People", role = "Roles", project = "Projects"
    var id: String { rawValue }
}

struct TeamDashboardView: View {
    @ObservedObject var space: TeamSpace
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock
    @State private var period: TeamPeriod = .week
    @State private var grouping: TeamGrouping = .member
    @State private var showMembers = false
    @State private var showSettings = false
    @State private var showShared = false

    var body: some View {
        Group {
            if let s = space.state, let me = space.me {
                content(s, me)
            } else if let s = space.state, space.wasRefused {
                waiting("Your request to join \(s.settings.name) was declined, or this Mac was removed.", code: nil)
            } else {
                waiting("Waiting for an owner or admin to approve this Mac.", code: space.myCode)
            }
        }
        .navigationTitle(space.name)
        .sheet(isPresented: $showMembers) { TeamMembersSheet(space: space) }
        .sheet(isPresented: $showSettings) { TeamSettingsSheet(space: space) }
        .sheet(isPresented: $showShared) { SharedWorkSheet(space: space) }
    }

    private func waiting(_ text: String, code: String?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "person.badge.clock").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(text).readingFont(1).multilineTextAlignment(.center)
            if let code {
                Text("Device code: \(code)").readingFont(2, bold: true, digits: true)
                Text("Tell the admin this code so they can check it matches before approving.").readingFont(-1).foregroundStyle(.secondary)
            }
            Button("Check Now") { space.syncNow() }
            if let err = space.lastError { Text(err).foregroundStyle(.orange).readingFont(-1) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var canLogAnything: Bool {
        guard let s = space.state, let me = space.me else { return false }
        return s.projects.keys.contains { s.access(me, project: $0)?.canLog == true }
    }

    private var pickers: some View {
        Group {
            Picker("Period", selection: $period) { ForEach(TeamPeriod.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("Group by", selection: $grouping) { ForEach(TeamGrouping.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    private func actions(_ inRange: [TimeEntry], _ s: TeamState) -> some View {
        Group {
            Button { export(inRange, s) } label: { Label("Export CSV…", systemImage: "square.and.arrow.up") }
                .disabled(inRange.isEmpty).fixedSize()
            if canLogAnything {
                Button { showShared = true } label: { Label("Log Shared Work…", systemImage: "person.3") }.fixedSize()
            }
            Button { showMembers = true } label: { Label("People & Roles", systemImage: "person.2") }.fixedSize()
            if space.isAdmin {
                Button { showSettings = true } label: { Label("Team Settings", systemImage: "gearshape") }.fixedSize()
            }
        }
    }

    private func content(_ s: TeamState, _ me: UUID) -> some View {
        let now = clock.now
        let range = period.interval(now: now)
        let visible = s.visibleEntries(for: me)
        let inRange = visible.filter { $0.start < range.end && ($0.end ?? now) > range.start }
        let total = inRange.reduce(0) { $0 + teamDuration($1, s, now: now, in: range) }
        let live = visible.filter { $0.isRunning && (s.members[$0.memberID ?? UUID()]?.shareLive ?? false) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if space.isAdmin && !space.openRequests.isEmpty {
                    HStack {
                        Image(systemName: "person.crop.circle.badge.plus").foregroundStyle(.orange)
                        Text("\(space.openRequests.count) request(s) to join the team")
                        Spacer()
                        Button("Review…") { showMembers = true }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                }
                if let err = space.lastError {
                    Label(err, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).readingFont(-1)
                }
                if let notice = space.recoveryNotice {
                    HStack(alignment: .top) {
                        Label(notice, systemImage: "arrow.clockwise.circle.fill").readingFont(-1)
                        Spacer()
                        Button("OK") { space.recoveryNotice = nil }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
                }
                if !space.sharedAdded.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("Added to your time", systemImage: "person.3.fill").fontWeight(.semibold)
                            Spacer()
                            Button("OK") { space.sharedAdded = [] }
                        }
                        ForEach(space.sharedAdded) { w in
                            Text(sharedLine(w, s)).readingFont(-1)
                        }
                        Text("Not there? Delete the entry in Time Entries; it will not come back.").readingFont(-2).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.10)))
                }
                // One row when it fits; otherwise the buttons move under the pickers instead of being cut off.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { pickers; Spacer(minLength: 8); actions(inRange, s) }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) { pickers }
                        HStack(spacing: 12) { actions(inRange, s) }
                    }
                }
                HStack(spacing: 10) {
                    stat(store.fmt(total), "\(period.rawValue.lowercased()), whole team")
                    stat("\(live.count) / \(s.members.values.filter { $0.removedAt == nil }.count)", "working now")
                    stat("\(s.projects.values.filter { !$0.archived }.count)", "team projects")
                }
                if !live.isEmpty {
                    Text("Working now").readingFont(0, bold: true)
                    ForEach(live.sorted { $0.start < $1.start }) { e in
                        let m = s.members[e.memberID ?? UUID()]
                        HStack(spacing: 8) {
                            Avatar(member: m)
                            Text(m?.name ?? "?").fontWeight(.semibold)
                            Text(s.tasks[e.taskID].map { t in (s.projects[t.projectID]?.name ?? "") + " › " + t.name } ?? "—")
                                .foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            if let r = e.roleID.flatMap({ s.roles[$0] }) { RoleTag(role: r) }
                            Text("● " + store.fmt(e.rawDuration(now: now))).foregroundStyle(.green).readingFont(0, digits: true)
                        }
                    }
                }
                Text("Time by \(grouping.rawValue.lowercased())").readingFont(0, bold: true)
                let rows = groupRows(inRange, s, now)
                let maxValue = rows.map(\.seconds).max() ?? 1
                if rows.isEmpty { Text("No time in this period.").foregroundStyle(.secondary) }
                ForEach(rows, id: \.id) { r in
                    HStack(spacing: 8) {
                        Circle().fill(r.color).frame(width: 10, height: 10)
                        Text(r.name).frame(width: 160, alignment: .leading).lineLimit(1)
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 3).fill(r.color.opacity(0.8))
                                .frame(width: max(2, g.size.width * r.seconds / max(maxValue, 1)))
                        }
                        .frame(height: 10)
                        Text(store.fmt(r.seconds)).readingFont(0, digits: true).frame(width: 70, alignment: .trailing)
                    }
                }
                matrix(inRange, s, now)
            }
            .padding(16)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).readingFont(4, bold: true, digits: true)
            Text(label).readingFont(-2).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }

    private struct Row { var id: String; var name: String; var color: Color; var seconds: Double }

    private func groupRows(_ entries: [TimeEntry], _ s: TeamState, _ now: Date) -> [Row] {
        var rows: [String: Row] = [:]
        let range = period.interval(now: now)
        for e in entries {
            let d = teamDuration(e, s, now: now, in: range)
            let r: Row
            switch grouping {
            case .member:
                let m = s.members[e.memberID ?? UUID()]
                r = Row(id: m?.id.uuidString ?? "?", name: m?.name ?? "?", color: Color(hex: m?.colorHex ?? "#64748B"), seconds: 0)
            case .role:
                let role = e.roleID.flatMap { s.roles[$0] }
                r = Row(id: role?.id.uuidString ?? "none", name: role?.name ?? "No role", color: Color(hex: role?.colorHex ?? "#94A3B8"), seconds: 0)
            case .project:
                let p = s.tasks[e.taskID].flatMap { s.projects[$0.projectID] }
                r = Row(id: p?.id.uuidString ?? "?", name: p?.name ?? "—", color: Color(hex: p?.colorHex ?? "#888888"), seconds: 0)
            }
            rows[r.id, default: r].seconds += d
        }
        return rows.values.sorted { $0.seconds > $1.seconds }
    }

    @ViewBuilder
    private func matrix(_ entries: [TimeEntry], _ s: TeamState, _ now: Date) -> some View {
        let range = period.interval(now: now)
        let projectTotals = Dictionary(grouping: entries) { s.tasks[$0.taskID]?.projectID ?? UUID() }
            .mapValues { $0.reduce(0) { $0 + teamDuration($1, s, now: now, in: range) } }
        let projects = projectTotals.sorted { $0.value > $1.value }.prefix(6).compactMap { s.projects[$0.key] }
        let people = Set(entries.compactMap(\.memberID)).compactMap { s.members[$0] }.sorted { $0.name < $1.name }
        if !projects.isEmpty && people.count > 1 {
            Text("People × projects").readingFont(0, bold: true)
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        Text("")
                        ForEach(projects) { p in Text(p.name).fontWeight(.semibold).lineLimit(1).frame(maxWidth: 120, alignment: .leading) }
                    }
                    Divider()
                    ForEach(people) { m in
                        GridRow {
                            HStack(spacing: 6) {
                                Avatar(member: m, size: 18)
                                Text(m.name)
                            }
                            ForEach(projects) { p in
                                let v = entries.filter { $0.memberID == m.id && s.tasks[$0.taskID]?.projectID == p.id }
                                    .reduce(0) { $0 + teamDuration($1, s, now: now, in: range) }
                                Text(v > 0 ? store.fmt(v) : "–").readingFont(0, digits: true).foregroundStyle(v > 0 ? .primary : .secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func sharedLine(_ w: TeamSharedWork, _ s: TeamState) -> String {
        let who = s.members[w.organizer]?.name ?? "Someone"
        let task = s.tasks[w.taskID].map { t in (s.projects[t.projectID]?.name ?? "") + " › " + t.name } ?? "—"
        let when = w.start.formatted(date: .abbreviated, time: .shortened) + "–" + w.end.formatted(date: .omitted, time: .shortened)
        return "\(who): \(task), \(when)" + (w.note.isEmpty ? "" : " — " + w.note)
    }

    private func export(_ entries: [TimeEntry], _ s: TeamState) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(space.name) \(period.rawValue).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let iso = ISO8601DateFormatter()
        let now = Date()
        // Hours and Amount count only the part of each entry inside the chosen period (Start/End are the
        // whole entry), so an entry across midnight is never billed twice by two exports.
        let range = period.interval(now: now)
        var lines = [["Member", "Role", "Source", "Client", "Project", "Task", "Start", "End", "Hours", "Amount", "Note"].joined(separator: ",")]
        for e in entries.sorted(by: { $0.start < $1.start }) {
            let t = s.tasks[e.taskID]
            let p = t.flatMap { s.projects[$0.projectID] }
            let c = p?.clientID.flatMap { s.clients[$0] }
            let note = s.settings.notesVisible || e.memberID == space.me ? e.note : ""
            let fields = [s.members[e.memberID ?? UUID()]?.name ?? "", e.roleID.flatMap { s.roles[$0]?.name } ?? "", space.name,
                          c?.name ?? "", p?.name ?? "", t?.name ?? "", iso.string(from: e.start), e.end.map(iso.string) ?? "",
                          String(format: "%.2f", teamDuration(e, s, now: now, in: range) / 3600), String(format: "%.2f", teamAmount(e, s, now: now, in: range)), note]
            lines.append(fields.map(Exporter.csvField).joined(separator: ","))
        }
        do { try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic) }
        catch { store.lastError = "Export failed: " + error.localizedDescription }
    }
}

struct RoleTag: View {
    let role: TeamRole
    var body: some View {
        Text(role.name).readingFont(-2)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .overlay(Capsule().stroke(Color(hex: role.colorHex), lineWidth: 1))
    }
}

// MARK: People & roles

struct TeamMembersSheet: View {
    @ObservedObject var space: TeamSpace
    @Environment(\.dismiss) private var dismiss
    @State private var approving: TeamJoinRequest?
    @State private var editingRole: TeamRole?
    @State private var editingMember: TeamMember?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let s = space.state {
                    if !space.openRequests.isEmpty {
                        Section("Requests to join") {
                            ForEach(space.openRequests) { r in
                                let canApprove = space.isAdmin || (r.member != nil && r.member == space.me)
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(r.member.flatMap { s.members[$0]?.name }.map { "\($0) (another device)" } ?? r.name).fontWeight(.semibold)
                                        Text("\(r.deviceName) · code \(r.code)").readingFont(-2, digits: true).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if space.isAdmin { Button("Decline") { space.refuse(r) } }
                                    Button("Approve…") { approving = r }.disabled(!canApprove)
                                }
                            }
                        }
                    }
                    Section("People") {
                        ForEach(s.members.values.sorted { ($0.removedAt == nil ? 0 : 1, $0.name) < ($1.removedAt == nil ? 0 : 1, $1.name) }) { m in
                            let devices = s.devices.values.filter { $0.memberID == m.id && $0.revokedAt == nil }
                            HStack {
                                Avatar(member: m)
                                VStack(alignment: .leading) {
                                    Text(m.name + (m.id == space.me ? " (you)" : "")).fontWeight(.semibold)
                                    Text(m.removedAt == nil ? "\(m.level.label) · \(devices.count) device(s)" : "Removed").readingFont(-2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if space.isAdmin || m.id == space.me { Button("Edit…") { editingMember = m } }
                            }
                        }
                    }
                    Section("Roles") {
                        ForEach(s.roles.values.filter { !$0.archived }.sorted { $0.name < $1.name }) { r in
                            HStack {
                                RoleTag(role: r)
                                if let rate = r.hourlyRate { Text(Formatting.money(rate, currency: Store.shared.data.settings.currencyCode) + "/h").foregroundStyle(.secondary) }
                                Spacer()
                                if space.isAdmin { Button("Edit…") { editingRole = r } }
                            }
                        }
                        if space.isAdmin { Button("Add Role…") { editingRole = TeamRole(name: "") } }
                        if s.roles.isEmpty { Text("Roles say what someone was doing: Designer, Developer, QA…").foregroundStyle(.secondary) }
                    }
                    if let mine = space.me, !s.devices.values.filter({ $0.memberID == mine && $0.revokedAt == nil }).isEmpty {
                        Section("Your devices") {
                            ForEach(s.devices.values.filter { $0.memberID == mine && $0.revokedAt == nil }.sorted { $0.name < $1.name }) { d in
                                HStack {
                                    Text(d.name.isEmpty ? d.id : d.name)
                                    Text(TeamCrypto.shortCode(d.key)).readingFont(-2, digits: true).foregroundStyle(.secondary)
                                    Spacer()
                                    if d.id != space.local.deviceID {
                                        Button("Remove") {
                                            if confirm("Remove \(d.name)?", "That device can no longer add time to the team.", button: "Remove") { space.revokeDevice(d) }
                                        }
                                    } else { Text("this Mac").foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding()
        }
        .frame(width: 560, height: 560)
        .sheet(item: $approving) { r in ApproveSheet(space: space, request: r) }
        .sheet(item: $editingRole) { r in RoleEditor(space: space, draft: r) }
        .sheet(item: $editingMember) { m in MemberEditor(space: space, draft: m) }
    }
}

struct ApproveSheet: View {
    @ObservedObject var space: TeamSpace
    let request: TeamJoinRequest
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var level: TeamLevel = .member
    @State private var color = Color.projectPresets[1]
    @State private var picks: [UUID: ProjectAccess] = [:]
    @State private var roles: [UUID: UUID] = [:]
    @State private var codeChecked = false

    private var levelChoices: [TeamLevel] {
        space.myLevel == .owner ? [.member, .viewer, .admin] : [.member, .viewer]
    }

    var body: some View {
        let s = space.state
        let existing = request.member.flatMap { s?.members[$0] }
        VStack(spacing: 0) {
            Form {
                Section {
                    Text("Ask \(existing?.name ?? request.name) to read the device code on their screen. It must be \(request.code).")
                    Toggle("The code matches", isOn: $codeChecked)
                }
                if let existing {
                    Section { Text("Adds \(request.deviceName) as another device of \(existing.name).") }
                } else {
                    Section("Person") {
                        TextField("Name", text: $name)
                        if space.isAdmin {
                            Picker("Team access", selection: $level) {
                                ForEach(levelChoices) { Text($0.label).tag($0) }
                            }
                        }
                        HStack {
                            Text("Colour")
                            Spacer()
                            ForEach(Color.projectPresets, id: \.self) { hex in
                                Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(Color.primary, lineWidth: color == hex ? 2 : 0))
                                    .onTapGesture { color = hex }
                            }
                        }
                    }
                    if let s, level != .admin {
                        Section("Projects") {
                            ForEach(s.projects.values.filter { !$0.archived }.sorted { $0.name < $1.name }) { p in
                                HStack {
                                    Text(p.name)
                                    Spacer()
                                    Picker("", selection: Binding(get: { picks[p.id] }, set: { picks[p.id] = $0 })) {
                                        Text("Not on it").tag(ProjectAccess?.none)
                                        ForEach(ProjectAccess.allCases) { Text($0.label).tag(ProjectAccess?.some($0)) }
                                    }
                                    .labelsHidden().frame(width: 130)
                                    if picks[p.id] != nil {
                                        Picker("", selection: Binding(get: { roles[p.id] }, set: { roles[p.id] = $0 })) {
                                            Text("No role").tag(UUID?.none)
                                            ForEach(s.roles.values.filter { !$0.archived }.sorted { $0.name < $1.name }) { Text($0.name).tag(UUID?.some($0.id)) }
                                        }
                                        .labelsHidden().frame(width: 120)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Approve") {
                    if existing != nil {
                        space.approve(request, newMember: nil, assigns: [])
                    } else {
                        var m = TeamMember(id: UUID(), name: name.trimmingCharacters(in: .whitespaces), colorHex: color, level: level)
                        m.shareLive = true
                        let a = picks.map { TeamAssign(projectID: $0.key, memberID: m.id, access: $0.value, roleID: roles[$0.key]) }
                        space.approve(request, newMember: m, assigns: level == .admin ? [] : a)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!codeChecked || (existing == nil && name.trimmingCharacters(in: .whitespaces).isEmpty))
            }
            .padding()
        }
        .frame(width: 520, height: 520)
        .onAppear { name = request.name }
    }
}

struct RoleEditor: View {
    @ObservedObject var space: TeamSpace
    @State var draft: TeamRole
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $draft.name)
                HStack {
                    Text("Colour")
                    Spacer()
                    ForEach(Color.projectPresets, id: \.self) { hex in
                        Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.primary, lineWidth: draft.colorHex == hex ? 2 : 0))
                            .onTapGesture { draft.colorHex = hex }
                    }
                }
                Toggle("Own hourly rate", isOn: Binding(get: { draft.hourlyRate != nil }, set: { draft.hourlyRate = $0 ? 0 : nil }))
                if draft.hourlyRate != nil {
                    TextField("Rate (\(Store.shared.data.settings.currencyCode))", value: Binding(get: { draft.hourlyRate ?? 0 }, set: { draft.hourlyRate = $0 }), format: .number)
                }
                Toggle("Archived", isOn: $draft.archived)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { space.save(role: draft); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 400)
    }
}

struct MemberEditor: View {
    @ObservedObject var space: TeamSpace
    @State var draft: TeamMember
    @Environment(\.dismiss) private var dismiss

    private var levelChoices: [TeamLevel] {
        space.myLevel == .owner ? [.member, .viewer, .admin] : [.member, .viewer]
    }

    var body: some View {
        let isOwner = draft.level == .owner
        let canSetLevel = space.isAdmin && !isOwner && draft.id != space.me
            && (space.myLevel == .owner || draft.level != .admin)
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $draft.name)
                HStack {
                    Text("Colour")
                    Spacer()
                    ForEach(Color.projectPresets, id: \.self) { hex in
                        Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.primary, lineWidth: draft.colorHex == hex ? 2 : 0))
                            .onTapGesture { draft.colorHex = hex }
                    }
                }
                if canSetLevel {
                    Picker("Team access", selection: $draft.level) {
                        ForEach(levelChoices) { Text($0.label).tag($0) }
                    }
                    Toggle("Removed from the team", isOn: Binding(get: { draft.removedAt != nil }, set: { draft.removedAt = $0 ? Date() : nil }))
                    Text("Removed people keep the time they logged before, but cannot add more.").readingFont(-2).foregroundStyle(.secondary)
                } else {
                    LabeledContent("Team access", value: draft.level.label)
                }
                if draft.id == space.me {
                    Toggle("Show my running timer to the team", isOn: $draft.shareLive)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    space.save(member: draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 420)
    }
}

/// Work done together (a meeting, an event, an errand): logged once for everyone or the people chosen.
struct SharedWorkSheet: View {
    @ObservedObject var space: TeamSpace
    @Environment(\.dismiss) private var dismiss
    @State private var taskID: UUID?
    @State private var start = Calendar.current.date(byAdding: .hour, value: -1, to: Date())!
    @State private var end = Date()
    @State private var note = ""
    @State private var everyone = true
    @State private var chosen: Set<UUID> = []
    @State private var includeMe = true
    @State private var error: String?

    /// Managers (and admins) may log for others without taking part themselves.
    private var isManager: Bool {
        guard let s = space.state, let t = taskID.flatMap({ s.tasks[$0] }) else { return false }
        return s.access(space.me, project: t.projectID) == .manager
    }
    private var count: Int {
        let me = space.me
        if everyone { return people.filter { $0.id != me }.count + (includeMe || !isManager ? 1 : 0) }
        return chosen.filter { $0 != me }.count + (includeMe || !isManager ? 1 : 0)
    }

    private var tasks: [(id: UUID, label: String)] {
        guard let s = space.state, let me = space.me else { return [] }
        return s.tasks.values.filter { !$0.completed && s.access(me, project: $0.projectID)?.canLog == true }
            .map { t in (t.id, (s.projects[t.projectID]?.name ?? "") + " › " + t.name) }
            .sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
    }

    /// People who can log time on the task's project (Viewers cannot).
    private var people: [TeamMember] {
        guard let s = space.state, let t = taskID.flatMap({ s.tasks[$0] }) else { return [] }
        return s.members.values.filter { $0.removedAt == nil && s.access($0.id, project: t.projectID)?.canLog == true }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Text("For work done together, such as a meeting, an event or an errand. Each person's TimeCraft adds this time to their own entries; anyone can delete theirs.")
                    .readingFont(-2).foregroundStyle(.secondary)
                Picker("Task", selection: $taskID) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(tasks, id: \.id) { Text($0.label).tag(UUID?.some($0.id)) }
                }
                DatePicker("Start", selection: $start)
                DatePicker("End", selection: $end)
                TextField("Note", text: $note)
                Toggle("Everyone on this project", isOn: $everyone)
                if !everyone {
                    ForEach(people.filter { $0.id != space.me }) { m in
                        Toggle(m.name, isOn: Binding(
                            get: { chosen.contains(m.id) },
                            set: { on in if on { chosen.insert(m.id) } else { chosen.remove(m.id) } }))
                    }
                }
                if isManager {
                    Toggle("Include me (I took part)", isOn: $includeMe)
                } else {
                    Text("Your own time is always included.").readingFont(-2).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Log for \(count)") {
                    guard let taskID else { return }
                    do {
                        try space.logSharedWork(taskID: taskID, start: start, end: end, note: note,
                                                people: everyone ? people.map(\.id) : Array(chosen), includeMe: includeMe)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(taskID == nil || end <= start || count == 0)
            }
            .padding()
        }
        .frame(width: 480, height: 520)
    }
}

struct TeamSettingsSheet: View {
    @ObservedObject var space: TeamSpace
    @State private var draft = TeamSettings(name: "")
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Team name", text: $draft.name)
                Toggle("Contributors see everyone's time on their projects", isOn: $draft.membersSeeAll)
                Toggle("Contributors can add tasks to their projects", isOn: $draft.contributorsAddTasks)
                Toggle("Show notes to the team", isOn: $draft.notesVisible)
                Picker("Lock entries older than", selection: $draft.lockDays) {
                    Text("Never").tag(0)
                    ForEach([7, 14, 30, 60, 90], id: \.self) { Text("\($0) days").tag($0) }
                }
                Text("Anyone with access to the team folder can read its files. These settings only change what TimeCraft shows.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { space.save(settings: draft); dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 460)
        .onAppear { if let s = space.state { draft = s.settings } }
    }
}

// MARK: Projects

/// The "Team" part of the project editor.
struct ProjectTeamSection: View {
    @Binding var draft: Project
    let isNew: Bool
    @ObservedObject private var teams = TeamManager.shared
    @State private var showMembers = false

    var body: some View {
        let adminTeams = teams.spaces.filter(\.isAdmin)
        if let team = draft.teamID, let space = teams.space(team) {
            Section("Team") {
                LabeledContent("Belongs to", value: space.name)
                if !isNew {
                    Button("People on This Project…") { showMembers = true }
                }
                if !space.isAdmin {
                    Text("Only the team's owner or admins change team projects. Your changes here are not sent.")
                        .readingFont(-2).foregroundStyle(.secondary)
                }
            }
            .sheet(isPresented: $showMembers) { ProjectMembersSheet(space: space, projectID: draft.id) }
        } else if !adminTeams.isEmpty {
            Section("Team") {
                if isNew {
                    Picker("Belongs to", selection: $draft.teamID) {
                        Text("Personal").tag(UUID?.none)
                        ForEach(adminTeams) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                } else {
                    Menu("Move to a Team…") {
                        ForEach(adminTeams) { space in
                            Button(space.name) {
                                guard confirm("Move \"\(draft.name)\" to \(space.name)?",
                                              "Its tasks and your time on it go to the team folder, where the team can see them. Your other Macs on an older TimeCraft stop seeing it. A backup is made first.",
                                              button: "Move") else { return }
                                do { try space.share(projectID: draft.id); draft.teamID = space.id }
                                catch { space.lastError = error.localizedDescription }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct ProjectMembersSheet: View {
    @ObservedObject var space: TeamSpace
    let projectID: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let s = space.state, let me = space.me {
                    let mine = s.access(me, project: projectID)
                    let canEdit = mine == .manager
                    Section("People on \(s.projects[projectID]?.name ?? "this project")") {
                        ForEach(s.members.values.filter { $0.removedAt == nil }.sorted { $0.name < $1.name }) { m in
                            let a = s.assigns[TeamAssign.key(projectID, m.id)]
                            HStack {
                                Avatar(member: m)
                                Text(m.name)
                                if m.level.isAdmin { Text("(\(m.level.label): manages every project)").readingFont(-2).foregroundStyle(.secondary) }
                                Spacer()
                                Picker("", selection: Binding<ProjectAccess?>(
                                    get: { a?.access },
                                    set: { v in
                                        if let v { space.save(assign: TeamAssign(projectID: projectID, memberID: m.id, access: v, roleID: a?.roleID)) }
                                        else if let a { space.remove(assign: a) }
                                    })) {
                                    Text("Not on it").tag(ProjectAccess?.none)
                                    ForEach(ProjectAccess.allCases.filter { space.isAdmin || $0 != .manager || a?.access == .manager }) { Text($0.label).tag(ProjectAccess?.some($0)) }
                                }
                                .labelsHidden().frame(width: 130)
                                .disabled(!canEdit || (!space.isAdmin && (m.level.isAdmin || (a?.access == .manager && m.id != me))))
                                Picker("", selection: Binding<UUID?>(
                                    get: { a?.roleID },
                                    set: { v in if var x = a { x.roleID = v; space.save(assign: x) } })) {
                                    Text("No role").tag(UUID?.none)
                                    ForEach(s.roles.values.filter { !$0.archived }.sorted { $0.name < $1.name }) { Text($0.name).tag(UUID?.some($0.id)) }
                                }
                                .labelsHidden().frame(width: 120)
                                .disabled(!canEdit || a == nil)
                            }
                        }
                    }
                    if !canEdit { Text("Only managers of this project, admins and the owner change who is on it.").foregroundStyle(.secondary) }
                }
            }
            .formStyle(.grouped)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }.padding()
        }
        .frame(width: 600, height: 480)
    }
}

/// Role choice for a running or edited team entry.
struct TeamRolePicker: View {
    @EnvironmentObject var store: Store
    let entryID: UUID
    @ObservedObject private var teams = TeamManager.shared

    var body: some View {
        if let e = store.entry(entryID), let team = store.teamID(forTask: e.taskID), let space = teams.space(team), let s = space.state {
            let roles = s.roles.values.filter { !$0.archived }.sorted { $0.name < $1.name }
            HStack(spacing: 6) {
                Image(systemName: "person.2").foregroundStyle(.secondary)
                Text(space.name).readingFont(-2).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if !roles.isEmpty {
                    Picker("Role", selection: Binding<UUID?>(
                        get: { store.entry(entryID)?.roleID },
                        set: { v in store.updateEntry(entryID) { $0.roleID = v } })) {
                        Text("No role").tag(UUID?.none)
                        ForEach(roles) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 140)
                }
            }
        }
    }
}

// MARK: Settings › Teams

struct TeamsSettingsView: View {
    @ObservedObject private var teams = TeamManager.shared
    @State private var showCreate = false
    @State private var showJoin = false

    var body: some View {
        Form {
            Section {
                Text("A team shares a folder in OneDrive, Dropbox or Google Drive. Everyone logs time with TimeCraft, and each project says whether it is personal or belongs to a team. Your personal sync and data stay as they are.")
                    .readingFont(-1).foregroundStyle(.secondary)
                HStack {
                    Button("Create a Team…") { showCreate = true }
                    Button("Join a Team…") { showJoin = true }
                }
            }
            ForEach(teams.spaces) { space in TeamStatusSection(space: space) }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showCreate) { CreateTeamSheet() }
        .sheet(isPresented: $showJoin) { JoinTeamSheet() }
    }
}

private struct TeamStatusSection: View {
    @ObservedObject var space: TeamSpace
    @ObservedObject private var teams = TeamManager.shared

    var body: some View {
        Section(space.name) {
            LabeledContent("Folder", value: space.folderURL.path)
            LabeledContent("You", value: space.me.flatMap { space.state?.members[$0] }.map { "\($0.name) · \($0.level.label)" } ?? (space.wasRefused ? "Not approved" : "Waiting for approval"))
            LabeledContent("This Mac's code", value: space.myCode)
            if let s = space.state {
                LabeledContent("People and devices", value: plural(s.members.values.filter { $0.removedAt == nil }.count, "person", "people") + " · " + plural(s.devices.values.filter { $0.memberID != nil && $0.revokedAt == nil }.count, "device", "devices"))
            }
            if let last = space.lastSync { LabeledContent("Last sync", value: last.formatted(date: .omitted, time: .standard)) }
            if let err = space.lastError { Text(err).foregroundStyle(.orange) }
            if let n = space.heldDeletions {
                Button("Send These \(n) Deletions Anyway") { space.pushHeldDeletionsAnyway() }
            }
            ForEach(space.problems, id: \.self) { p in Text(p).foregroundStyle(.orange).readingFont(-1) }
            HStack {
                Button("Sync Now") { space.syncNow() }
                Button("Copy Invitation") {
                    let text = "Join the TimeCraft team \"\(space.name)\": add the shared folder \"\(space.folderURL.lastPathComponent == TeamSpace.folderName ? space.folderURL.deletingLastPathComponent().lastPathComponent : space.folderURL.lastPathComponent)\" to your cloud drive, then in TimeCraft choose Settings › Teams › Join a Team. Team code: \(TeamCrypto.shortCode(space.state?.genesis.key ?? ""))."
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Spacer()
                Button("Leave Team…", role: .destructive) { leave() }
            }
        }
    }

    private func leave() {
        let a = NSAlert()
        a.messageText = "Leave \(space.name)?"
        a.informativeText = "This Mac stops syncing with the team. What you logged stays in the team folder. You can keep a personal copy of your own hours."
        a.addButton(withTitle: "Leave and Keep My Hours")
        a.addButton(withTitle: "Leave")
        a.addButton(withTitle: "Cancel")
        let keepMine: Bool
        switch a.runModal() {
        case .alertFirstButtonReturn: keepMine = true
        case .alertSecondButtonReturn: keepMine = false
        default: return
        }
        // A Focus session on one of this team's tasks ends with the team.
        let focus = FocusEngine.shared
        if focus.isActive, let t = focus.taskID, Store.shared.teamID(forTask: t) == space.id { focus.stop() }
        do { try teams.leave(space, keepMine: keepMine) }
        catch {
            let b = NSAlert()
            b.messageText = "Could not leave \(space.name)"
            b.informativeText = error.localizedDescription
            b.runModal()
        }
    }
}

private func pickFolder(_ prompt: String) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = prompt
    return panel.runModal() == .OK ? panel.url : nil
}

struct CreateTeamSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var myName = NSFullUserName()
    @State private var folder: URL?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Team name", text: $name)
                TextField("Your name", text: $myName)
                HStack {
                    Text(folder?.path ?? "No folder chosen").foregroundStyle(folder == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose Folder…") { folder = pickFolder("Use for Team") }
                }
                Text("Pick a folder in your cloud drive. TimeCraft creates \"\(TeamSpace.folderName)\" inside it. Share that folder with your team, with permission to edit.")
                    .readingFont(-2).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") {
                    guard let folder else { return }
                    do {
                        let s = try TeamSpace.create(name: name.trimmingCharacters(in: .whitespaces), myName: myName.trimmingCharacters(in: .whitespaces), picked: folder)
                        TeamManager.shared.add(s)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(folder == nil || name.trimmingCharacters(in: .whitespaces).isEmpty || myName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 480)
    }
}

struct JoinTeamSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var folder: URL?
    @State private var preview: (TeamGenesis, [TeamMember])?
    @State private var myName = NSFullUserName()
    @State private var existing: UUID?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                HStack {
                    Text(folder?.path ?? "No folder chosen").foregroundStyle(folder == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose Shared Folder…") {
                        folder = pickFolder("Join")
                        error = nil
                        preview = folder.flatMap(TeamSpace.previewMembers)
                        if folder != nil && preview == nil { error = "No team found there. Pick the shared folder (or the \"\(TeamSpace.folderName)\" folder inside it) once it has downloaded." }
                    }
                }
                if let p = preview {
                    LabeledContent("Team", value: p.0.name)
                    LabeledContent("Team code", value: TeamCrypto.shortCode(p.0.key))
                    Text("Check the team code with the person who invited you.").readingFont(-2).foregroundStyle(.secondary)
                    Picker("I am", selection: $existing) {
                        Text("New to this team").tag(UUID?.none)
                        ForEach(p.1) { Text("\($0.name), adding this Mac").tag(UUID?.some($0.id)) }
                    }
                    if existing == nil { TextField("Your name", text: $myName) }
                    else { Text("Approve this Mac from one of your other devices (Teams › People & Roles), or ask an admin.").readingFont(-2).foregroundStyle(.secondary) }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Ask to Join") {
                    guard let folder else { return }
                    do {
                        let name = existing.flatMap { id in preview?.1.first { $0.id == id }?.name } ?? myName.trimmingCharacters(in: .whitespaces)
                        let s = try TeamSpace.join(picked: folder, myName: name, existing: existing)
                        TeamManager.shared.add(s)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(preview == nil || (existing == nil && myName.trimmingCharacters(in: .whitespaces).isEmpty))
            }
            .padding()
        }
        // A grouped Form sheet keeps the height it opened with; leave room for the team preview.
        .frame(width: 500, height: 380)
    }
}

/// "1 person", "2 people".
func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
