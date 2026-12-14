import SwiftUI
import AppKit

struct MenuBarLabel: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock
    @EnvironmentObject var focus: FocusEngine

    var body: some View {
        let s = store.data.settings
        let running = store.runningEntries
        if let phase = focus.phase {
            Text("\(Image(systemName: phase.icon)) \(countdownString(focus.remaining(now: clock.now)))\(focus.isPaused ? " ⏸" : "")")
        } else if running.isEmpty {
            if s.menuShowDailyTotal {
                Text("\(Image(systemName: "clock")) \(store.fmt(store.todayTotal(now: clock.now)))")
            } else {
                Image(systemName: "clock")
            }
        } else {
            Text("\(Image(systemName: "timer")) \(runningText(running, s))")
        }
    }

    private func runningText(_ running: [TimeEntry], _ s: AppSettings) -> String {
        var parts: [String] = []
        if s.menuShowTaskName, let first = running.last, let t = store.task(first.taskID) {
            parts.append(t.name.count > 24 ? String(t.name.prefix(23)) + "…" : t.name)
        }
        if s.menuShowRunningTime, let first = running.last {
            parts.append(store.fmt(first.rawDuration(now: clock.now), seconds: true))
        }
        if s.menuShowDailyTotal {
            parts.append("Σ " + store.fmt(store.todayTotal(now: clock.now)))
        }
        return parts.joined(separator: "  ")
    }
}

struct MenuBarView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock
    @EnvironmentObject var focus: FocusEngine
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let running = store.runningEntries
        let focusTaskRecording = focus.taskID.flatMap { store.runningEntry(for: $0) } != nil
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Today").readingFont(0, bold: true)
                Spacer()
                Text(store.fmt(store.todayTotal(now: clock.now))).readingFont(0, bold: true, digits: true)
                if focus.isActive || store.data.settings.focus.enabled && store.data.settings.focus.focusOnStart {
                    Text("· \(store.completedFocusCount())/\(store.data.settings.focus.dailyTarget) focus")
                        .readingFont(-2).foregroundStyle(.secondary)
                }
            }

            // A focus session on a break, paused or waiting to start (nothing recording).
            if focus.isActive && !focusTaskRecording {
                FocusIdleCard()
            }

            if running.isEmpty && !focus.isActive {
                Text("No timer running").foregroundStyle(.secondary)
            } else {
                ForEach(running) { e in RunningCard(entry: e) }
            }

            Divider()

            FocusStartOptions()

            TaskStartRow()

            let selected = store.data.lastTaskID
            let recent = store.recentTasks(limit: 5).filter { $0.id != selected }
            if !recent.isEmpty {
                Text("Recent tasks").readingFont(-2).foregroundStyle(.secondary)
                ForEach(recent) { t in
                    let active = TimerControl.isActive(taskID: t.id)
                    Button {
                        store.data.lastTaskID = t.id
                        TimerControl.toggle(taskID: t.id)
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(store.color(forTask: t.id)).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(t.name).lineLimit(1)
                                Text(store.projectName(forTask: t.id)).readingFont(-2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: active ? "stop.fill" : "play.fill")
                                .foregroundStyle(active ? Color.red : Color.accentColor)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack {
                Button("Open TimeCraft") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            if store.data.settings.hotkeyEnabled {
                Text("Start/stop last task from anywhere: \(HotKeyManager.displayString)")
                    .readingFont(-2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 330)
    }
}

/// Focus session with nothing recording: on a break, paused, or ready for the next interval.
private struct FocusIdleCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock
    @EnvironmentObject var focus: FocusEngine

    var body: some View {
        let phase = focus.phase ?? .work
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(focus.isReady ? "Next: \(phase.title)" : (focus.isPaused ? "\(phase.title) (paused)" : phase.title),
                      systemImage: phase.icon)
                    .fontWeight(.semibold)
                    .foregroundStyle(phase == .work ? Color.accentColor : Color.green)
                Spacer()
                Text(countdownString(focus.remaining(now: clock.now))).readingFont(3, digits: true)
            }
            if let t = focus.taskID, let task = store.task(t) {
                Text("\(task.name) · \(store.projectName(forTask: t)) · \(focus.preset.name)")
                    .readingFont(-2).foregroundStyle(.secondary).lineLimit(1)
            }
            ProgressView(value: focus.progress(now: clock.now))
            HStack {
                if focus.isPaused {
                    Button(focus.isReady ? (phase == .work ? "Start Focus" : "Start Break") : "Resume") { focus.resume() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Pause") { focus.pause() }
                }
                Button(phase == .work ? "Skip" : "Skip Break") { focus.skip() }
                Spacer()
                Button("End Session") { focus.stop() }
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct RunningCard: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock
    @EnvironmentObject var focus: FocusEngine
    let entry: TimeEntry

    var body: some View {
        let inFocus = focus.isActive && focus.taskID == entry.taskID && focus.phase == .work
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(store.color(forTask: entry.taskID)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 0) {
                    Text(store.task(entry.taskID)?.name ?? "—").fontWeight(.semibold).lineLimit(1)
                    Text(store.projectName(forTask: entry.taskID)).readingFont(-2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    if inFocus {
                        Text(countdownString(focus.remaining(now: clock.now)))
                            .readingFont(3, digits: true)
                            .foregroundStyle(Color.accentColor)
                        Text("recorded \(store.fmt(entry.rawDuration(now: clock.now), seconds: true))")
                            .readingFont(-2, digits: true).foregroundStyle(.secondary)
                    } else {
                        Text(store.fmt(entry.rawDuration(now: clock.now), seconds: true))
                            .readingFont(3, digits: true)
                    }
                }
            }
            if inFocus {
                HStack(spacing: 6) {
                    Image(systemName: "timer").foregroundStyle(Color.accentColor)
                    Text("Focus · \(focus.preset.name) · interval \(min(focus.cycleCount + 1, max(1, focus.preset.intervalsBeforeLongBreak))) of \(max(1, focus.preset.intervalsBeforeLongBreak))")
                        .readingFont(-2).foregroundStyle(.secondary)
                }
                ProgressView(value: focus.progress(now: clock.now))
            }
            TeamRolePicker(entryID: entry.id)
            TextField("Note", text: Binding(
                get: { store.entry(entry.id)?.note ?? "" },
                set: { v in store.updateEntry(entry.id) { $0.note = v } }
            ))
            .textFieldStyle(.roundedBorder)
            HStack {
                if inFocus {
                    Button("Pause") { focus.pause() }
                    Button("Skip to Break") { focus.skip() }
                } else {
                    Text("Started earlier:").readingFont(-2).foregroundStyle(.secondary)
                    Button("5 min") { store.moveStart(entryID: entry.id, by: -300) }
                    Button("15 min") { store.moveStart(entryID: entry.id, by: -900) }
                }
                Spacer()
                Button {
                    TimerControl.stop(entryID: entry.id)
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .tint(.red)
                .buttonStyle(.borderedProminent)
                .help(inFocus ? "Stop recording and end the focus session" : "Stop recording")
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Shows the task you're working on (or last worked on), lets you pick another, and starts/stops it.
struct TaskStartRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var focus: FocusEngine

    private var selectedID: UUID? {
        if let id = store.data.lastTaskID, store.task(id) != nil { return id }
        return store.runningEntries.last?.taskID ?? store.taskChoices().first?.id
    }

    var body: some View {
        let choices = store.taskChoices(including: selectedID)
        if choices.isEmpty {
            Text("Add a project and a task in TimeCraft to start tracking.")
                .readingFont(-2).foregroundStyle(.secondary)
        } else {
            let sel = selectedID
            let active = sel.map { TimerControl.isActive(taskID: $0) } ?? false
            HStack(spacing: 8) {
                Circle().fill(sel.map { store.color(forTask: $0) } ?? .gray).frame(width: 10, height: 10)
                Picker("Task", selection: Binding(
                    get: { sel ?? choices[0].id },
                    set: { store.data.lastTaskID = $0 }
                )) {
                    ForEach(choices) { c in Text(c.label).tag(c.id) }
                }
                .labelsHidden()
                Button {
                    if let id = sel { TimerControl.toggle(taskID: id) }
                } label: {
                    Label(active ? "Stop" : "Start", systemImage: active ? "stop.fill" : "play.fill")
                        .frame(minWidth: 56)
                }
                .buttonStyle(.borderedProminent)
                .tint(active ? .red : .accentColor)
                .help(active ? "Stop this task" : (store.data.settings.focus.enabled && store.data.settings.focus.focusOnStart
                    ? "Start with focus: \(store.data.settings.focus.selectedPreset.name)" : "Start recording"))
            }
        }
    }
}
