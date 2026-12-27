import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The sounds a focus alarm can use: the macOS system sounds or the person's own file.
enum AlarmSounds {
    static let system = ["Glass", "Hero", "Ping", "Purr", "Submarine", "Blow", "Bottle", "Frog", "Funk", "Morse", "Pop", "Sosumi", "Tink", "Basso"]
    /// Value of `alarmSound` when the person's own file is used.
    static let custom = "Custom"

    enum FileError: LocalizedError {
        case tooBig, notAudio
        var errorDescription: String? {
            switch self {
            case .tooBig: return "That file is larger than 50 MB. Choose a shorter sound."
            case .notAudio: return "TimeCraft could not play that file. Choose an MP3, M4A, WAV or AIFF file."
            }
        }
    }

    static var customFolder: URL { AppPaths.supportFolder.appendingPathComponent("Sounds", isDirectory: true) }

    static func customURL(_ fileName: String?) -> URL? {
        guard let name = fileName.map({ ($0 as NSString).lastPathComponent }), !name.isEmpty else { return nil }
        let url = customFolder.appendingPathComponent(name)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && !isFolder.boolValue ? url : nil
    }

    /// The chosen sound. If it is missing (a removed file, a name from another version),
    /// falls back to the default, so the alarm is never silent without a reason.
    static func load(_ s: FocusSettings) -> NSSound? {
        let chosen = s.alarmSound == custom
            ? customURL(s.alarmCustomFile).flatMap { NSSound(contentsOf: $0, byReference: false) }
            : NSSound(named: NSSound.Name(s.alarmSound))
        return chosen ?? NSSound(named: NSSound.Name(FocusSettings().alarmSound))
    }

    /// Copies a sound into TimeCraft's folder, so it keeps working if the original is moved.
    /// Returns the name to keep in settings. `previous` is the name settings held until now:
    /// that copy is replaced. Anything else in the folder is not ours and is left alone.
    static func install(_ source: URL, replacing previous: String?) throws -> String {
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 50_000_000 else { throw FileError.tooBig }
        let bytes = try Data(contentsOf: source)
        guard let sound = NSSound(data: bytes), sound.duration > 0 else { throw FileError.notAudio }
        let fm = FileManager.default
        try fm.createDirectory(at: customFolder, withIntermediateDirectories: true)
        let old = customURL(previous)
        var name = source.lastPathComponent
        // Never write over a file that is not our own previous copy.
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var number = 2
        while name != old?.lastPathComponent, fm.fileExists(atPath: customFolder.appendingPathComponent(name).path) {
            name = "\(base) \(number)" + (ext.isEmpty ? "" : ".\(ext)")
            number += 1
        }
        try bytes.write(to: customFolder.appendingPathComponent(name), options: .atomic)
        if let old, old.lastPathComponent != name { try? fm.removeItem(at: old) }
        return name
    }
}

/// When the sound is struck during one alarm.
struct AlarmPlan: Equatable {
    /// Seconds from one strike to the next.
    let interval: TimeInterval
    let strikes: Int
    /// When the alarm is silent, counted from the first strike. Always the time that was set.
    let end: TimeInterval

    static let untilStoppedLimit: TimeInterval = 600
    /// Longer sounds (usually the person's own file) are not struck again while still playing.
    static let longSound: TimeInterval = 3
    /// No strike starts this close to the end, where it would only be a click.
    static let shortestStrike: TimeInterval = 0.25

    init(soundLength: TimeInterval, settings s: FocusSettings) {
        let length = max(0.1, soundLength)
        let total = s.alarmUntilStopped ? Self.untilStoppedLimit : TimeInterval(max(1, s.alarmSeconds))
        let isLong = length > Self.longSound
        interval = isLong ? length : max(0.2, s.alarmInterval)
        strikes = max(1, Int(((total - Self.shortestStrike) / interval).rounded(.down)) + 1)
        end = total
    }
}

/// Rings when a focus interval or break ends: strikes the chosen sound several times, and
/// keeps a notice on screen, above other apps, until the person answers it.
final class FocusAlarm: ObservableObject {
    static let shared = FocusAlarm()
    @Published private(set) var isRinging = false

    /// Strikes that may still be ringing out. Each is its own copy, so they can overlap.
    private var playing: [NSSound] = []
    private var striker: Timer?
    private var ender: Timer?
    /// The last moments fade out, because the last strike is usually still ringing.
    private static let fade: TimeInterval = 0.2
    private var panel: NSPanel?

    func ring(title: String, body: String, settings: FocusSettings) {
        dismiss()
        play(settings)
        showPanel(title: title, body: body)
    }

    /// Settings › Play: exactly what the alarm will sound like, without the notice.
    func preview(_ settings: FocusSettings) {
        silence()
        play(settings)
    }

    /// Stops the sound and closes the notice.
    func dismiss() {
        silence()
        panel?.close()
        panel = nil
    }

    /// Stops the sound only.
    func silence() {
        striker?.invalidate()
        ender?.invalidate()
        striker = nil
        ender = nil
        playing.forEach { $0.stop() }
        playing = []
        if isRinging { isRinging = false }
    }

    private func play(_ settings: FocusSettings) {
        guard let sound = AlarmSounds.load(settings) else { return }
        let plan = AlarmPlan(soundLength: sound.duration, settings: settings)
        isRinging = true
        strike(sound, volume: settings.alarmVolume)
        if plan.strikes > 1 {
            var left = plan.strikes - 1
            let t = Timer(timeInterval: plan.interval, repeats: true) { [weak self] t in
                self?.strike(sound, volume: settings.alarmVolume)
                left -= 1
                if left == 0 { t.invalidate() }
            }
            RunLoop.main.add(t, forMode: .common)
            striker = t
        }
        let endsAt = Date().addingTimeInterval(plan.end)
        let e = Timer(fire: endsAt.addingTimeInterval(-Self.fade), interval: 0.02, repeats: true) { [weak self] _ in
            guard let self else { return }
            let left = endsAt.timeIntervalSinceNow
            if left <= 0 { return self.silence() }
            self.playing.forEach { $0.volume = Float(settings.alarmVolume * min(1, left / Self.fade)) }
        }
        RunLoop.main.add(e, forMode: .common)
        ender = e
    }

    private func strike(_ sound: NSSound, volume: Double) {
        playing.removeAll { !$0.isPlaying }
        guard let s = sound.copy() as? NSSound else { return }
        s.volume = Float(volume)
        s.play()
        playing.append(s)
    }

    private func showPanel(title: String, body: String) {
        let host = FirstClickHostingView(rootView: FocusAlarmView(title: title, message: body))
        let size = host.fittingSize
        let p = AlarmPanel(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.contentView = host
        p.isReleasedWhenClosed = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let screen = NSScreen.main {
            p.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - size.width / 2,
                                     y: screen.visibleFrame.maxY - size.height - 24))
        }
        p.orderFrontRegardless()
        panel = p
        NSAccessibility.post(element: p, notification: .announcementRequested,
                             userInfo: [.announcement: "\(title). \(body)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// Borderless panels refuse key status by default, which would leave the buttons without keyboard use.
private final class AlarmPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Lets a button work on the first click while another app is in front.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct FocusAlarmView: View {
    let title: String
    let message: String
    @ObservedObject private var alarm = FocusAlarm.shared
    @ObservedObject private var focus = FocusEngine.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "bell.and.waves.left.and.right.fill")
                    .font(.system(size: 32))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold())
                    Text(message).font(.body)
                }
            }
            HStack {
                Spacer()
                // Always laid out, so the notice does not change size when the next phase is ready.
                Button("Start \(focus.phase?.title ?? "Next")") { focus.resume() }
                    .opacity(focus.isReady ? 1 : 0)
                    .disabled(!focus.isReady)
                    .accessibilityHidden(!focus.isReady)
                Button(alarm.isRinging ? "Stop Alarm" : "Close") { alarm.dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(width: 440)
        .background(Color(red: 0.72, green: 0.20, blue: 0.08), in: RoundedRectangle(cornerRadius: 16))
        .environment(\.colorScheme, .dark)
    }
}

/// Settings › Focus › Sounds: which alarm, how loud, how long and how fast.
struct AlarmSoundSettings: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var alarm = FocusAlarm.shared
    @State private var fileError: String?

    var body: some View {
        let f = store.data.settings.focus
        HStack {
            Picker("Alarm", selection: $store.data.settings.focus.alarmSound) {
                if let name = f.alarmCustomFile {
                    Section("My sound") { Text(name).tag(AlarmSounds.custom) }
                }
                Section("macOS") { ForEach(AlarmSounds.system, id: \.self) { Text($0).tag($0) } }
            }
            .onChange(of: f.alarmSound) { alarm.silence() }
            Button(alarm.isRinging ? "Stop" : "Play") {
                if alarm.isRinging { alarm.silence() } else { alarm.preview(store.data.settings.focus) }
            }
        }
        Button("Use My Own Sound…") { chooseFile() }
        if let fileError { Text(fileError).foregroundStyle(.red) }
        if f.alarmSound == AlarmSounds.custom && AlarmSounds.customURL(f.alarmCustomFile) == nil {
            Text("That sound file is missing, so \(FocusSettings().alarmSound) plays instead.").foregroundStyle(.orange)
        }
        Slider(value: $store.data.settings.focus.alarmVolume, in: 0...1) { Text("Alarm volume") }
        Toggle("Ring until I stop it (up to 10 minutes)", isOn: $store.data.settings.focus.alarmUntilStopped)
        if !f.alarmUntilStopped {
            Stepper("Ring for \(f.alarmSeconds) \(f.alarmSeconds == 1 ? "second" : "seconds")", value: $store.data.settings.focus.alarmSeconds, in: 1...60)
        }
        Picker("Repeat the sound", selection: $store.data.settings.focus.alarmInterval) {
            ForEach(FocusSettings.alarmIntervals, id: \.self) { Text("Every \($0.formatted()) s").tag($0) }
        }
        Text("Sounds longer than 3 seconds play to the end before they repeat. When an interval or break ends, a notice also stays on top of other apps until you close it. The alarm follows your Mac's volume, so it is silent while the Mac is muted.")
            .readingFont(-2).foregroundStyle(.secondary)
    }

    private func chooseFile() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.audio]
        open.message = "Choose a sound for the focus alarm. TimeCraft keeps its own copy."
        guard open.runModal() == .OK, let url = open.url else { return }
        do {
            alarm.silence()
            store.data.settings.focus.alarmCustomFile = try AlarmSounds.install(url, replacing: store.data.settings.focus.alarmCustomFile)
            store.data.settings.focus.alarmSound = AlarmSounds.custom
            fileError = nil
        } catch {
            fileError = error.localizedDescription
        }
    }
}
