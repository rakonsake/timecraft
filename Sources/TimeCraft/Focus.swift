import Foundation
import SwiftUI
import AppKit
import Charts
import UserNotifications

/// Focus sessions: work intervals and breaks. A work interval on a task also records
/// time to that task, so focus time shows up in entries, reports and billing.
final class FocusEngine: ObservableObject {
    static let shared = FocusEngine()

    /// nil when no session is active
    @Published private(set) var phase: FocusPhase?
    @Published private(set) var endsAt: Date?
    /// Set while paused, and while a phase is ready but not started yet.
    @Published private(set) var pausedRemaining: TimeInterval?
    @Published private(set) var cycleCount = 0
    @Published var taskID: UUID?
    /// Interval lengths for the current session, captured when it starts.
    @Published private(set) var preset = FocusPreset(name: "Pomodoro")

    private var phaseStart: Date?
    /// Entries recorded during the current work interval.
    private var currentEntryIDs: [UUID] = []
    /// Distracting apps opened during the current work interval (see DistractionGuard).
    @Published private(set) var distractions = 0
    func noteDistraction() { if phase == .work && phaseStart != nil { distractions += 1 } }
    /// True while a work interval is counting down (not paused, not waiting).
    var isWorking: Bool { phase == .work && phaseStart != nil && pausedRemaining == nil }
    private var timer: Timer?
    private var tickSound: NSSound?
    private var askedForNotifications = false

    private var store: Store { Store.shared }
    private var settings: FocusSettings { store.data.settings.focus }

    var isActive: Bool { phase != nil }
    var isPaused: Bool { pausedRemaining != nil }
    /// Ready = waiting for you to start the next phase.
    var isReady: Bool { pausedRemaining != nil && phaseStart == nil }

    func length(of p: FocusPhase, preset: FocusPreset? = nil) -> TimeInterval {
        let pr = preset ?? self.preset
        switch p {
        case .work: return TimeInterval(max(1, pr.workMinutes) * 60)
        case .shortBreak: return TimeInterval(max(1, pr.shortBreakMinutes) * 60)
        case .longBreak: return TimeInterval(max(1, pr.longBreakMinutes) * 60)
        }
    }

    func remaining(now: Date = Date()) -> TimeInterval {
        if let p = pausedRemaining { return p }
        guard let e = endsAt else { return 0 }
        return max(0, e.timeIntervalSince(now))
    }

    func progress(now: Date = Date()) -> Double {
        guard let p = phase else { return 0 }
        return 1 - remaining(now: now) / length(of: p)
    }

    // MARK: Controls

    func startWork(taskID: UUID?, presetID: UUID? = nil) {
        guard !store.loadFailed, settings.enabled else { return }
        FocusAlarm.shared.dismiss()
        requestNotificationsIfNeeded()
        if isActive { finishCurrentWithoutAdvancing() }
        cycleCount = 0
        preset = settings.preset(presetID)
        self.taskID = taskID
        begin(.work)
    }

    func pause() {
        guard phase != nil, let e = endsAt, pausedRemaining == nil else { return }
        FocusAlarm.shared.dismiss()
        pausedRemaining = max(0, e.timeIntervalSince(Date()))
        endsAt = nil
        if phase == .work { stopTaskTimer(prompt: false) }
    }

    func resume() {
        guard let p = phase, let r = pausedRemaining else { return }
        FocusAlarm.shared.dismiss()
        if phaseStart == nil { phaseStart = Date() }
        endsAt = Date().addingTimeInterval(r)
        pausedRemaining = nil
        if p == .work { startRecording() }
        ensureTimer()
    }

    private func startRecording() {
        guard let t = taskID else { return }
        store.start(taskID: t)
        if let e = store.runningEntry(for: t), !currentEntryIDs.contains(e.id) { currentEntryIDs.append(e.id) }
    }

    func skip() {
        FocusAlarm.shared.dismiss()
        if isReady {
            // Skipping a phase that never started: just move on.
            advance(after: phase ?? .work, countedWork: false, announce: false)
        } else {
            finish(completed: false)
        }
    }

    /// Ends the whole session.
    func stop() {
        guard phase != nil else { return }
        FocusAlarm.shared.dismiss()
        finishCurrentWithoutAdvancing()
        reset()
    }

    func reset() {
        phase = nil
        endsAt = nil
        pausedRemaining = nil
        phaseStart = nil
        cycleCount = 0
        timer?.invalidate()
        timer = nil
    }

    /// Menu command and hotkey-friendly toggle.
    func toggleFromMenu() {
        if !isActive {
            let task = store.runningEntries.last?.taskID ?? store.data.lastTaskID
            startWork(taskID: task.flatMap { store.task($0) != nil ? $0 : nil }, presetID: settings.selectedPresetID)
        } else if isPaused {
            resume()
        } else {
            pause()
        }
    }

    // MARK: Internals

    private func begin(_ p: FocusPhase) {
        phase = p
        phaseStart = Date()
        endsAt = Date().addingTimeInterval(length(of: p))
        pausedRemaining = nil
        currentEntryIDs = []
        distractions = 0
        if p == .work { startRecording() }
        ensureTimer()
    }

    private func prepare(_ p: FocusPhase) {
        phase = p
        phaseStart = nil
        endsAt = nil
        currentEntryIDs = []
        pausedRemaining = length(of: p)
    }

    private func ensureTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let p = phase, let e = endsAt, pausedRemaining == nil else { return }
        if settings.tickingEnabled && (p == .work || settings.tickDuringBreaks) {
            if tickSound == nil { tickSound = NSSound(named: NSSound.Name("Tink")) }
            tickSound?.volume = Float(settings.tickingVolume)
            tickSound?.stop()
            tickSound?.play()
        }
        if Date() >= e { finish(completed: true) }
    }

    private func record(completed: Bool) {
        guard let p = phase, let s = phaseStart else { return }
        let end = min(Date(), endsAt ?? Date())
        // Only keep links to entries that still exist (very short ones may have been discarded).
        let links = currentEntryIDs.filter { store.entry($0) != nil }
        store.data.focusIntervals.append(
            FocusInterval(taskID: taskID, phase: p, start: s, end: max(end, s), completed: completed, entryIDs: links, distractions: p == .work ? distractions : 0))
    }

    private func finishCurrentWithoutAdvancing() {
        guard let p = phase else { return }
        if phaseStart != nil { record(completed: false) }
        if p == .work { stopTaskTimer(prompt: phaseStart != nil) }
    }

    private func finish(completed: Bool) {
        guard let p = phase else { return }
        // If the Mac slept past the end of the interval, stop recording at the planned end,
        // not at wake-up time.
        let stopAt = min(Date(), endsAt ?? Date())
        record(completed: completed)
        if p == .work { stopTaskTimer(prompt: true, at: stopAt) }
        advance(after: p, countedWork: p == .work && completed, announce: completed)
    }

    private func advance(after p: FocusPhase, countedWork: Bool, announce: Bool) {
        if p == .work {
            if countedWork { cycleCount += 1 }
            let long = cycleCount >= max(1, preset.intervalsBeforeLongBreak)
            if long { cycleCount = 0 }
            let next: FocusPhase = long ? .longBreak : .shortBreak
            if announce {
                let done = store.completedFocusCount()
                alarm(title: "Focus interval done",
                      body: "\(done) of \(settings.dailyTarget) today. Time for a \(long ? "long" : "short") break.")
            }
            if settings.autoStartBreaks { begin(next) } else { prepare(next) }
        } else {
            if announce { alarm(title: "Break is over", body: "Ready for the next focus interval?") }
            if settings.autoStartWork { begin(.work) } else { prepare(.work) }
        }
    }

    private func stopTaskTimer(prompt: Bool, at date: Date = Date()) {
        guard let t = taskID, let r = store.runningEntry(for: t) else { return }
        store.stop(entryID: r.id, at: date, prompt: prompt)
    }

    private func alarm(title: String, body: String) {
        FocusAlarm.shared.ring(title: title, body: body, settings: settings)
        guard settings.showNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    private func requestNotificationsIfNeeded() {
        guard !askedForNotifications, settings.showNotifications else { return }
        askedForNotifications = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}

/// The one place timers are started and stopped from the UI, so a focus session and the
/// time recording on its task always start and stop together.
enum TimerControl {
    private static var store: Store { .shared }
    private static var focus: FocusEngine { .shared }

    /// Starts recording on a task. With "Focus" ticked, this starts a focus session too.
    static func start(taskID: UUID, withFocus: Bool? = nil, presetID: UUID? = nil) {
        let f = store.data.settings.focus
        if f.enabled && (withFocus ?? f.focusOnStart) {
            // Order: a preset picked for this start, then the task's own preset, then the selected one.
            let taskPreset = store.task(taskID)?.focusPresetID.flatMap { id in f.presets.contains { $0.id == id } ? id : nil }
            focus.startWork(taskID: taskID, presetID: presetID ?? taskPreset ?? f.selectedPresetID)
        } else {
            if focus.isActive && !store.data.settings.allowSimultaneousTimers { focus.stop() }
            store.start(taskID: taskID)
        }
    }

    /// Stops a recording. If it belongs to the focus session, the whole session ends.
    static func stop(entryID: UUID) {
        guard let e = store.entry(entryID) else { return }
        if focus.isActive && focus.taskID == e.taskID {
            focus.stop()
        } else {
            store.stop(entryID: entryID)
        }
    }

    static func toggle(taskID: UUID) {
        if let r = store.runningEntry(for: taskID) {
            stop(entryID: r.id)
        } else if focus.isActive && focus.taskID == taskID {
            // Task is on a break or paused inside its session: pressing stop ends the session.
            focus.stop()
        } else {
            start(taskID: taskID)
        }
    }

    static func stopAll() {
        if focus.isActive { focus.stop() }
        store.stopAll()
    }

    /// Global hotkey: stop whatever runs, or restart the last task.
    static func toggleLast() {
        if focus.isActive || !store.runningEntries.isEmpty {
            stopAll()
        } else if let last = store.data.lastTaskID ?? store.data.entries.max(by: { $0.start < $1.start })?.taskID,
                  store.task(last) != nil {
            start(taskID: last)
        }
    }

    static func isActive(taskID: UUID) -> Bool {
        store.runningEntry(for: taskID) != nil || (focus.isActive && focus.taskID == taskID)
    }
}

/// Focus checkbox + preset menu shown wherever you start timers.
struct FocusStartOptions: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if store.data.settings.focus.enabled {
        HStack(spacing: 8) {
            Toggle(isOn: $store.data.settings.focus.focusOnStart) {
                Label("Focus", systemImage: "timer")
            }
            .toggleStyle(.checkbox)
            .help("When ticked, pressing play also starts a focus session, and recording stops when the focus interval ends.")
            if store.data.settings.focus.focusOnStart {
                PresetPicker().labelsHidden().fixedSize()
            }
        }
        }
    }
}

/// Preset menu: pick a preset, or create and edit presets right from here.
struct PresetPicker: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let f = store.data.settings.focus
        Menu {
            ForEach(f.presets) { p in
                Button {
                    store.data.settings.focus.selectedPresetID = p.id
                } label: {
                    if p.id == f.selectedPreset.id {
                        Label("\(p.name) (\(p.summary))", systemImage: "checkmark")
                    } else {
                        Text("\(p.name) (\(p.summary))")
                    }
                }
            }
            Divider()
            Button("New Preset…") { PresetsPanel.shared.show(addingNew: true) }
            Button("Edit Presets…") { PresetsPanel.shared.show(addingNew: false) }
        } label: {
            Text("\(f.selectedPreset.name) (\(f.selectedPreset.summary))")
        }
        .help("Focus preset. Choose New Preset… to make your own.")
    }
}

/// Floating window for creating and editing focus presets (works from the menu bar too).
final class PresetsPanel: NSObject, NSWindowDelegate {
    static let shared = PresetsPanel()
    private var panel: NSPanel?

    func show(addingNew: Bool) {
        let store = Store.shared
        var focusID: UUID?
        if addingNew {
            let p = FocusPreset(name: "Setting \(store.data.settings.focus.presets.count + 1)")
            store.data.settings.focus.presets.append(p)
            store.data.settings.focus.selectedPresetID = p.id
            focusID = p.id
        }
        DispatchQueue.main.async { [weak self] in self?.present(focusID: focusID) }
    }

    private func present(focusID: UUID?) {
        panel?.close()
        let view = VStack(alignment: .leading, spacing: 0) {
            PresetsEditor(highlightID: focusID)
            HStack {
                Spacer()
                Button("Done") { [weak self] in self?.panel?.close() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 520)
        .environmentObject(Store.shared)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
                        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        p.contentViewController = NSHostingController(rootView: view)
        p.title = "Focus Presets"
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.delegate = self
        p.center()
        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSPanel) === panel { panel = nil }
    }
}

/// List of presets with name and interval lengths. Used in the presets window and in Settings.
struct PresetsEditor: View {
    @EnvironmentObject var store: Store
    var highlightID: UUID?

    var body: some View {
        Form {
            Section {
                ForEach($store.data.settings.focus.presets) { $p in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: store.data.settings.focus.selectedPreset.id == p.id ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(Color.accentColor)
                                .onTapGesture { store.data.settings.focus.selectedPresetID = p.id }
                                .help("Use this preset")
                            TextField("Name", text: $p.name).textFieldStyle(.roundedBorder)
                            Button(role: .destructive) {
                                let id = p.id
                                DispatchQueue.main.async {
                                    store.data.settings.focus.presets.removeAll { $0.id == id }
                                }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .disabled(store.data.settings.focus.presets.count <= 1)
                            .help("Delete this preset")
                            .accessibilityLabel("Delete preset \(p.name)")
                        }
                        HStack {
                            Stepper("Focus \(p.workMinutes) min", value: $p.workMinutes, in: 1...240)
                            Stepper("Break \(p.shortBreakMinutes) min", value: $p.shortBreakMinutes, in: 1...60)
                        }
                        HStack {
                            Stepper("Long break \(p.longBreakMinutes) min", value: $p.longBreakMinutes, in: 1...120)
                            Stepper("after \(p.intervalsBeforeLongBreak) intervals", value: $p.intervalsBeforeLongBreak, in: 1...12)
                        }
                    }
                    .padding(6)
                    .background(p.id == highlightID ? Color.accentColor.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6))
                }
                Button {
                    let p = FocusPreset(name: "Setting \(store.data.settings.focus.presets.count + 1)")
                    store.data.settings.focus.presets.append(p)
                } label: {
                    Label("Add Preset", systemImage: "plus")
                }
            } header: {
                Text("Focus presets")
            } footer: {
                Text("Pick the preset you want next to the Focus checkbox when you start a timer.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

func countdownString(_ t: TimeInterval) -> String {
    let s = Int(t.rounded(.up))
    return String(format: "%02d:%02d", s / 60, s % 60)
}

// MARK: - Focus screen

struct FocusView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var clock: Clock
    @EnvironmentObject var focus: FocusEngine
    @State private var selectedTask: UUID?

    var body: some View {
        let s = store.data.settings.focus
        let todayDone = store.completedFocusCount()
        ScrollView {
            VStack(spacing: 24) {
                HStack {
                    Picker("Task", selection: $selectedTask) {
                        Text("No task (timer only)").tag(UUID?.none)
                        ForEach(store.taskChoices(including: selectedTask)) { c in Text(c.label).tag(UUID?.some(c.id)) }
                    }
                    .frame(maxWidth: 460)
                    .disabled(focus.isActive && focus.phase == .work && !focus.isPaused)
                    PresetPicker()
                        .frame(maxWidth: 260)
                        .disabled(focus.isActive)
                    Button("New Preset…") { PresetsPanel.shared.show(addingNew: true) }
                }

                ring

                controls

                VStack(spacing: 8) {
                    Text("Today: \(todayDone) of \(s.dailyTarget) focus intervals").readingFont(0, bold: true)
                    HStack(spacing: 6) {
                        ForEach(0..<max(s.dailyTarget, todayDone), id: \.self) { i in
                            Circle()
                                .fill(i < todayDone ? Color.accentColor : Color.secondary.opacity(0.25))
                                .frame(width: 14, height: 14)
                        }
                    }
                    if let t = focus.taskID ?? selectedTask, let task = store.task(t) {
                        let done = store.completedFocusCount(taskID: t)
                        if let est = task.estimatedIntervals, est > 0 {
                            Text("\(task.name): \(done) of \(est) estimated intervals")
                                .foregroundStyle(done > est ? Color.orange : Color.secondary)
                        } else {
                            Text("\(task.name): \(done) intervals so far").foregroundStyle(.secondary)
                        }
                    }
                }

                weekChart
                todayList
                FocusInsights(interval: Calendar.current.date(byAdding: .day, value: -29, to: Calendar.current.startOfDay(for: Date()))
                    .map { DateInterval(start: $0, end: Date().addingTimeInterval(1)) })
                    .frame(maxWidth: 640)
                Text("Insights cover the last 30 days. The Review section shows any week or month.").readingFont(-2).foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Focus")
        .onAppear {
            if selectedTask == nil { selectedTask = focus.taskID ?? store.data.lastTaskID.flatMap { store.task($0) != nil ? $0 : nil } }
        }
        .onChange(of: selectedTask) { _, t in
            // Changing task during a break or pause applies to the next work interval.
            if focus.isActive && (focus.phase != .work || focus.isPaused) { focus.taskID = t }
        }
    }

    private var ring: some View {
        let phase = focus.phase ?? .work
        let color: Color = phase == .work ? .accentColor : .green
        let remaining = focus.isActive ? focus.remaining(now: clock.now)
            : focus.length(of: .work, preset: store.data.settings.focus.selectedPreset)
        return ZStack {
            Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 14)
            Circle()
                .trim(from: 0, to: focus.isActive ? focus.progress(now: clock.now) : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: clock.now)
            VStack(spacing: 6) {
                Label(focus.isActive ? phase.title : "Ready to focus", systemImage: phase.icon)
                    .readingFont(0, bold: true)
                    .foregroundStyle(color)
                Text(countdownString(remaining))
                    .font(.system(size: 56, weight: .light, design: .rounded).monospacedDigit())
                if focus.isActive {
                    Text(focus.isReady ? "Press start when you're ready" : (focus.isPaused ? "Paused" : cycleText))
                        .readingFont(-2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 260, height: 260)
    }

    private var cycleText: String {
        let n = max(1, focus.preset.intervalsBeforeLongBreak)
        return "Interval \(min(focus.cycleCount + 1, n)) of \(n) before a long break"
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 12) {
            if !focus.isActive {
                Button {
                    focus.startWork(taskID: selectedTask, presetID: store.data.settings.focus.selectedPresetID)
                } label: {
                    Label("Start Focus", systemImage: "play.fill").frame(minWidth: 140)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                if focus.isPaused {
                    Button {
                        focus.resume()
                    } label: {
                        Label(focus.isReady ? "Start \(focus.phase?.title ?? "")" : "Resume", systemImage: "play.fill")
                            .frame(minWidth: 140)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                } else {
                    Button {
                        focus.pause()
                    } label: {
                        Label("Pause", systemImage: "pause.fill").frame(minWidth: 140)
                    }
                    .controlSize(.large)
                }
                Button {
                    focus.skip()
                } label: {
                    Label("Skip", systemImage: "forward.fill")
                }
                .controlSize(.large)
                .help("Skip to the next phase")
                Button(role: .destructive) {
                    focus.stop()
                } label: {
                    Label("End Session", systemImage: "stop.fill")
                }
                .controlSize(.large)
            }
        }
    }

    private struct DayCount: Identifiable {
        let day: Date
        let count: Int
        var id: Date { day }
    }

    @ViewBuilder
    private var weekChart: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days: [DayCount] = (0..<14).reversed().compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return DayCount(day: d, count: store.completedFocusCount(on: d))
        }
        if days.contains(where: { $0.count > 0 }) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Focus intervals, last 14 days").readingFont(0, bold: true)
                Chart(days) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Intervals", d.count))
                        .foregroundStyle(Color.accentColor)
                    RuleMark(y: .value("Target", store.data.settings.focus.dailyTarget))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                .frame(height: 160)
            }
            .frame(maxWidth: 640)
        }
    }

    @ViewBuilder
    private var todayList: some View {
        let cal = Calendar.current
        let items = store.data.focusIntervals.filter { cal.isDateInToday($0.start) }.sorted { $0.start > $1.start }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Today's intervals").readingFont(0, bold: true)
                ForEach(items) { i in
                    HStack {
                        Image(systemName: i.phase.icon).foregroundStyle(i.phase == .work ? Color.accentColor : Color.green)
                        Text("\(i.start.formatted(date: .omitted, time: .shortened)) – \(i.end.formatted(date: .omitted, time: .shortened))")
                            .monospacedDigit()
                        Text(i.phase.title)
                        if let t = i.taskID, let task = store.task(t) {
                            Text("· \(task.name)").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(i.completed ? "done" : "skipped")
                            .readingFont(-2)
                            .foregroundStyle(i.completed ? Color.green : Color.secondary)
                    }
                }
            }
            .frame(maxWidth: 640)
        }
    }
}
