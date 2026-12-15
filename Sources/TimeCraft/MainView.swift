import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case projects, focus, entries, diary, reports, review, archive
    var id: String { rawValue }
    var title: String {
        switch self {
        case .projects: return "Projects"
        case .focus: return "Focus"
        case .diary: return "Diary"
        case .entries: return "Time Entries"
        case .reports: return "Reports"
        case .review: return "Review"
        case .archive: return "Archive"
        }
    }
    var icon: String {
        switch self {
        case .projects: return "folder"
        case .focus: return "timer"
        case .diary: return "book"
        case .entries: return "list.bullet.rectangle"
        case .reports: return "chart.bar"
        case .review: return "calendar.badge.checkmark"
        case .archive: return "archivebox"
        }
    }
}

/// A sidebar row: one of the fixed sections, or a team.
enum NavTarget: Hashable {
    case item(SidebarItem)
    case team(UUID)
}

struct MainView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var teams = TeamManager.shared
    @State private var nav: NavTarget? = .item(.projects)

    private var selection: SidebarItem? {
        get { if case .item(let i) = nav { return i } else { return nil } }
        nonmutating set { nav = newValue.map { .item($0) } }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $nav) {
                ForEach(SidebarItem.allCases.filter { $0 != .focus || store.data.settings.focus.enabled }) { item in
                    Label(item.title, systemImage: item.icon).tag(NavTarget.item(item))
                }
                if !teams.spaces.isEmpty {
                    Section("Teams") {
                        ForEach(teams.spaces) { space in
                            TeamSidebarRow(space: space).tag(NavTarget.team(space.id))
                        }
                    }
                }
            }
            .onChange(of: store.data.settings.focus.enabled) { _, enabled in
                if !enabled && selection == .focus { selection = .projects }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 280)
            .background {
                // Command-1 … Command-7 switch sections.
                let items = SidebarItem.allCases.filter { $0 != .focus || store.data.settings.focus.enabled }
                ForEach(Array(items.enumerated()), id: \.element) { i, item in
                    Button(item.title) { selection = item }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                        .opacity(0).frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                }
            }
            .safeAreaInset(edge: .bottom) { TodaySummary().padding(10) }
        } detail: {
            VStack(spacing: 0) {
                if let err = store.lastError {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(err).readingFont(-1)
                        Spacer()
                        Button("Dismiss") { store.lastError = nil }
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.12))
                }
                Group {
                    if case .team(let id) = nav, let space = teams.space(id) {
                        TeamDashboardView(space: space)
                    } else {
                    switch selection ?? .projects {
                    case .projects: ProjectsView()
                    case .focus: if store.data.settings.focus.enabled { FocusView() } else { ProjectsView() }
                    case .entries: EntriesView()
                    case .diary: DiaryView()
                    case .reports: ReportsView()
                    case .review: ReviewView()
                    case .archive: ArchiveView()
                    }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationSplitViewColumnWidth(min: 640, ideal: 900)
        }
    }
}

struct TodaySummary: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Today").readingFont(-2).foregroundStyle(.secondary)
            Text(store.fmt(store.todayTotal(now: clock.now)))
                .readingFont(3, bold: true, digits: true)
            let goal = store.data.settings.workingDayHours * 3600
            if goal > 0 {
                ProgressView(value: min(1, store.todayTotal(now: clock.now) / goal))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Strip of running timers shown above the project list.
struct RunningTimersBar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock

    var body: some View {
        let running = store.runningEntries
        if !running.isEmpty {
            VStack(spacing: 6) {
                ForEach(running) { e in
                    HStack(spacing: 10) {
                        Circle().fill(store.color(forTask: e.taskID)).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(store.task(e.taskID)?.name ?? "—").fontWeight(.semibold)
                            Text(store.projectName(forTask: e.taskID)).readingFont(-2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(store.fmt(e.rawDuration(now: clock.now), seconds: true))
                            .readingFont(6, digits: true)
                        Button {
                            TimerControl.stop(entryID: e.id)
                        } label: {
                            Image(systemName: "stop.circle.fill").readingFont(6).foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .help("Stop timer")
                        .accessibilityLabel("Stop timer for \(store.task(e.taskID)?.name ?? "task")")
                    }
                }
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.08))
        }
    }
}

private struct TeamSidebarRow: View {
    @ObservedObject var space: TeamSpace
    var body: some View {
        HStack {
            Label(space.name, systemImage: "person.2")
            if space.isAdmin && !space.openRequests.isEmpty {
                Spacer()
                Text("\(space.openRequests.count)").readingFont(-2).padding(.horizontal, 6)
                    .background(Capsule().fill(Color.orange.opacity(0.3)))
            }
        }
    }
}
