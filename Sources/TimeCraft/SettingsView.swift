import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    @ObservedObject private var engine = FocusEngine.shared
    @State private var loginMessage = ""
    @State private var showImport = false
    var body: some View {
        if store.loadFailed { dataTab.frame(width: 620, height: 530) } else { TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            AppearanceSettings().tabItem { Label("Appearance", systemImage: "textformat.size") }
            focusTab.tabItem { Label("Focus", systemImage: "timer") }
            menuBar.tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }
            SyncSettingsView().tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
            TeamsSettingsView().tabItem { Label("Teams", systemImage: "person.2") }
            dataTab.tabItem { Label("Data", systemImage: "externaldrive") }
        }
        .frame(width: 690, height: 610) }
    }

    private func refreshLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        loginMessage = status == .requiresApproval ? "Allow TimeCraft in System Settings." : ""
    }

    private var general: some View {
        Form {
            Toggle("Open at Login", isOn: Binding(get: { launchAtLogin }, set: { on in
                do {
                    if on { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                    refreshLogin()
                } catch { refreshLogin(); loginMessage = error.localizedDescription }
            }))
            .onAppear { refreshLogin() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshLogin() }
            if !loginMessage.isEmpty {
                Text(loginMessage)
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            }
            Toggle("Allow several timers at once", isOn: $store.data.settings.allowSimultaneousTimers)
            Picker("Stop timer when idle for", selection: $store.data.settings.idleTimeoutMinutes) {
                Text("Never").tag(0)
                ForEach([5, 10, 15, 30, 60], id: \.self) { m in Text("\(m) minutes").tag(m) }
            }
            Picker("Ignore entries shorter than", selection: $store.data.settings.ignoreShorterThanSeconds) {
                Text("Keep all").tag(0)
                Text("30 seconds").tag(30)
                Text("1 minute").tag(60)
                Text("5 minutes").tag(300)
            }
            Picker("Ask for a diary note", selection: $store.data.settings.diaryPrompt) {
                ForEach(DiaryPromptMode.allCases) { m in Text(m.label).tag(m) }
            }
            Picker("Time format", selection: $store.data.settings.timeFormat) {
                ForEach(TimeFormat.allCases) { f in Text(f.label).tag(f) }
            }
            TextField("Currency code", text: $store.data.settings.currencyCode, prompt: Text("USD, EUR, THB…"))
            TextField("Working day (hours)", value: $store.data.settings.workingDayHours, format: .number)
            Toggle("Global hotkey \(HotKeyManager.displayString) starts/stops the last task", isOn: $store.data.settings.hotkeyEnabled)
                .onChange(of: store.data.settings.hotkeyEnabled) { store.applyHotkeySetting() }

        }
        .formStyle(.grouped)
    }

    private var focusTab: some View {
        Form {
            Toggle("Enable Focus", isOn: $store.data.settings.focus.enabled)
                .disabled(engine.isActive)
            if engine.isActive { Text("End your current session before turning off Focus.").readingFont(-2) }
            Toggle("Start Focus with task timers", isOn: $store.data.settings.focus.focusOnStart)
                .disabled(!store.data.settings.focus.enabled)
            Text("Shared with the Focus checkbox. Changes apply to the next timer.").readingFont(-2)
            Section("Focus presets") {
                ForEach(store.data.settings.focus.presets) { p in
                    LabeledContent(p.name, value: "\(p.summary), long \(p.longBreakMinutes) min after \(p.intervalsBeforeLongBreak)")
                }
                HStack {
                    Button("New Preset…") { PresetsPanel.shared.show(addingNew: true) }
                    Button("Edit Presets…") { PresetsPanel.shared.show(addingNew: false) }
                }
            }
            Section("Session") {
                Stepper("Daily target: \(store.data.settings.focus.dailyTarget) intervals", value: $store.data.settings.focus.dailyTarget, in: 1...30)
                Toggle("Start breaks automatically", isOn: $store.data.settings.focus.autoStartBreaks)
                Toggle("Start the next focus interval automatically", isOn: $store.data.settings.focus.autoStartWork)
                Text("Recording stops when a focus interval ends and starts again with the next interval.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
            DistractionSettings()
            Section("Sounds") {
                HStack {
                    Picker("Alarm", selection: $store.data.settings.focus.alarmSound) {
                        ForEach(FocusSettings.alarmSounds, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Play") {
                        let snd = NSSound(named: NSSound.Name(store.data.settings.focus.alarmSound))
                        snd?.volume = Float(store.data.settings.focus.alarmVolume)
                        snd?.play()
                    }
                }
                Slider(value: $store.data.settings.focus.alarmVolume, in: 0...1) { Text("Alarm volume") }
                Toggle("Ticking sound", isOn: $store.data.settings.focus.tickingEnabled)
                if store.data.settings.focus.tickingEnabled {
                    Slider(value: $store.data.settings.focus.tickingVolume, in: 0...1) { Text("Ticking volume") }
                    Toggle("Tick during breaks too", isOn: $store.data.settings.focus.tickDuringBreaks)
                }
                Toggle("Show notifications", isOn: $store.data.settings.focus.showNotifications)
            }
        }
        .formStyle(.grouped)
    }

    private var menuBar: some View {
        Form {
            Section("While a timer runs, show") {
                Toggle("Running time", isOn: $store.data.settings.menuShowRunningTime)
                Toggle("Task name", isOn: $store.data.settings.menuShowTaskName)
                Toggle("Today's total", isOn: $store.data.settings.menuShowDailyTotal)
            }
        }
        .formStyle(.grouped)
    }

    private var dataTab: some View {
        Form {
            Section("Storage") {
                LabeledContent("TimeCraft version", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))")
                LabeledContent("Data file", value: store.fileURL.path)
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.fileURL]) }
                    Button(store.backupRunning ? "Backing Up…" : "Back Up Now") { store.backupInBackground() }.disabled(store.loadFailed || store.backupRunning)
                }
                AttachmentStorage()
                Text("Every 8 hours, up to 30 backups. Keep each JSON beside its .files folder. Old backups may contain records only.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
            if let error = store.lastError { Text(error).foregroundStyle(.red) }
            Section("Import") {
                Button("Import Time from CSV…") { showImport = true }
                Text("Brings in sessions from a CSV file. Existing sessions are skipped and a backup is saved first.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
            .sheet(isPresented: $showImport) { ImportView().environmentObject(store) }
            MigrationControls()
            Section("Restore") {
                Button("Restore from Backup…") { restore() }
                Text(store.loadFailed ? "Choose a known good backup to resume." : "Current records and files are backed up first.")
                    .readingFont(-2).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func restore() {
        let panel = NSOpenPanel()
        panel.directoryURL = store.backupsURL
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard store.runningEntries.isEmpty && !engine.isActive else {
            store.lastError = "End timers and Focus before restoring."
            return
        }
        guard confirm("Restore from “\(url.lastPathComponent)”?", "This replaces all records. Existing documents are preserved. A connected Mac will sync the restored records.", button: "Restore") else { return }
        do {
            try store.restore(from: url)
            store.applyHotkeySetting()
        } catch {
            store.lastError = "Restore failed: \(error.localizedDescription)"
        }
    }
}
