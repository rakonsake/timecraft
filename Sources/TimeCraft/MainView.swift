import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case projects, focus, entries, diary, reports, archive
    var id: String { rawValue }
    var title: String {
        switch self {
        case .projects: return "Projects"
        case .focus: return "Focus"
        case .diary: return "Diary"
        case .entries: return "Time Entries"
        case .reports: return "Reports"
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
        case .archive: return "archivebox"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var store: Store
    @State private var selection: SidebarItem? = .projects

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(SidebarItem.allCases) { item in
                    Label(item.title, systemImage: item.icon).tag(item)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 280)
            .safeAreaInset(edge: .bottom) { TodaySummary().padding(10) }
        } detail: {
            VStack(spacing: 0) {
                if let err = store.lastError {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(err).font(.callout)
                        Spacer()
                        Button("Dismiss") { store.lastError = nil }
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.12))
                }
                Group {
                    switch selection ?? .projects {
                    case .projects: ProjectsView()
                    case .focus: FocusView()
                    case .entries: EntriesView()
                    case .diary: DiaryView()
                    case .reports: ReportsView()
                    case .archive: ArchiveView()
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
            Text("Today").font(.caption).foregroundStyle(.secondary)
            Text(store.fmt(store.todayTotal(now: clock.now)))
                .font(.title3.monospacedDigit().weight(.semibold))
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
                            Text(store.projectName(forTask: e.taskID)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(store.fmt(e.rawDuration(now: clock.now), seconds: true))
                            .font(.title2.monospacedDigit())
                        Button {
                            TimerControl.stop(entryID: e.id)
                        } label: {
                            Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .help("Stop timer")
                    }
                }
            }
            .padding(10)
            .background(Color.accentColor.opacity(0.08))
        }
    }
}
