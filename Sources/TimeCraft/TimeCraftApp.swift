import SwiftUI
import AppKit

@main
struct TimeCraftApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var store = Store.shared
    @StateObject private var clock = Clock.shared
    @StateObject private var focus = FocusEngine.shared

    var body: some Scene {
        WindowGroup("TimeCraft", id: "main") {
            Group { if store.loadFailed { RecoveryView() } else { MainView().readingFont() } }
                .environmentObject(store)
                .environmentObject(clock)
                .environmentObject(focus)
                .frame(minWidth: 900, minHeight: 560)
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Bigger Text") { TextSize.change(1) }.keyboardShortcut("+", modifiers: .command)
                Button("Smaller Text") { TextSize.change(-1) }.keyboardShortcut("-", modifiers: .command)
                Button("Actual Text Size") { TextSize.reset() }.keyboardShortcut("0", modifiers: .command)
                Divider()
            }
            CommandMenu("Timer") {
                Button("Start / Stop Last Task") { TimerControl.toggleLast() }
                    .keyboardShortcut("t", modifiers: [.command, .shift]).disabled(store.loadFailed)
                Button("Start / Pause Focus Session") { FocusEngine.shared.toggleFromMenu() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(store.loadFailed || !store.data.settings.focus.enabled)
                Button("Stop All Timers") { TimerControl.stopAll() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(store.runningEntries.isEmpty && !focus.isActive)
            }
        }

        MenuBarExtra {
            Group { if store.loadFailed { RecoveryView() } else { MenuBarView().readingFont() } }
                .environmentObject(store)
                .environmentObject(clock)
                .environmentObject(focus)
        } label: {
            MenuBarLabel()
                .environmentObject(store)
                .environmentObject(clock)
                .environmentObject(focus)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().readingFont()
                .environmentObject(store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var idleTimer: Timer?
    private var backupTimer: Timer?
    private var idleSince: Date?
    private var promptShowing = false
    private var sleepStart: Date?

    func applicationDidFinishLaunching(_ notification: Notification) {
        HotKeyManager.shared.action = { TimerControl.toggleLast() }
        Store.shared.onEntryFinished = { id in DiaryPrompter.shared.maybePrompt(entryID: id) }
        Store.shared.applyHotkeySetting()
        SyncEngine.shared.start()
        TeamManager.shared.start()
        AppActivity.watch()
        DistractionGuard.shared.start()
        AttachmentSync.shared.start()
        // A Mac that sleeps with a timer running: on wake, ask what to do with the sleep time,
        // using the same choices as idle detection (when idle detection is on).
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleepStart = Date()
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, let since = self.sleepStart else { return }
            self.sleepStart = nil
            let minutes = Store.shared.data.settings.idleTimeoutMinutes
            // Focus sessions handle sleep themselves (recording stops at the planned end).
            let focusTask = FocusEngine.shared.isActive ? FocusEngine.shared.taskID : nil
            let others = Store.shared.runningEntries.filter { $0.taskID != focusTask }
            guard minutes > 0, !others.isEmpty, Date().timeIntervalSince(since) >= Double(minutes * 60), !self.promptShowing else { return }
            self.promptIdle(since: since)
        }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.checkIdle()
        }
        backupTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Store.shared.backupIfNeeded()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let store = Store.shared
        if !store.runningEntries.isEmpty {
            let a = NSAlert()
            a.messageText = "A timer is still running."
            a.informativeText = "Stop it before quitting? If you keep it running, it keeps counting and will still be running when you open TimeCraft again."
            a.addButton(withTitle: "Stop Timer and Quit")
            a.addButton(withTitle: "Keep Running and Quit")
            a.addButton(withTitle: "Cancel")
            switch a.runModal() {
            case .alertFirstButtonReturn:
                FocusEngine.shared.reset()
                store.stopAll(prompt: false)
            case .alertSecondButtonReturn: break
            default: return .terminateCancel
            }
        }
        store.saveNow()
        SyncEngine.shared.pushLocalChanges()
        return .terminateNow
    }

    // MARK: Idle detection

    private func checkIdle() {
        let store = Store.shared
        let minutes = store.data.settings.idleTimeoutMinutes
        guard minutes > 0, !store.runningEntries.isEmpty else {
            idleSince = nil
            return
        }
        guard !promptShowing else { return }
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if let since = idleSince {
            if idle < 10 {
                idleSince = nil
                promptIdle(since: since)
            }
        } else if idle >= Double(minutes * 60) {
            idleSince = Date().addingTimeInterval(-idle)
        }
    }

    private func promptIdle(since: Date) {
        let store = Store.shared
        let running = store.runningEntries
        guard !running.isEmpty else { return }
        promptShowing = true
        defer { promptShowing = false }

        let t = since.formatted(date: .omitted, time: .shortened)
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "You have been away since \(t)."
        a.informativeText = "What should happen to the running timer?"
        a.addButton(withTitle: "Stop at \(t)")
        a.addButton(withTitle: "Stop at \(t) and Start Again Now")
        a.addButton(withTitle: "Keep the Time")
        switch a.runModal() {
        case .alertFirstButtonReturn:
            FocusEngine.shared.reset()
            store.stopAll(at: since)
        case .alertSecondButtonReturn:
            let taskIDs = running.map(\.taskID)
            FocusEngine.shared.reset()
            store.stopAll(at: since, prompt: false)
            let allow = store.data.settings.allowSimultaneousTimers
            store.data.settings.allowSimultaneousTimers = true
            taskIDs.forEach { store.start(taskID: $0) }
            store.data.settings.allowSimultaneousTimers = allow
        default:
            break
        }
    }
}
