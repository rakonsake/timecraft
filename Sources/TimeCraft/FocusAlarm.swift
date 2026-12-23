import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The sounds a focus alarm can use: TimeCraft's own, the macOS system sounds, or the person's file.
enum AlarmSounds {
    /// Files in Resources/Sounds, made by design/make_sounds.py. No other app uses them.
    static let builtIn = ["Alarm Bell", "Digital Alarm", "Rising Chime", "Marimba", "Big Gong", "Siren", "Air Horn", "Emergency"]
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

    static var builtInFolder: URL? { Bundle.main.resourceURL?.appendingPathComponent("Sounds", isDirectory: true) }
    static var customFolder: URL { AppPaths.supportFolder.appendingPathComponent("Sounds", isDirectory: true) }

    static func customURL(_ fileName: String?) -> URL? {
        guard let name = fileName.map({ ($0 as NSString).lastPathComponent }), !name.isEmpty else { return nil }
        let url = customFolder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The chosen sound. If it is missing (a removed file, a name from another version),
    /// falls back to one that exists, so the alarm is never silent without a reason.
    static func load(_ s: FocusSettings, builtInFolder: URL? = AlarmSounds.builtInFolder) -> NSSound? {
        func own(_ name: String) -> NSSound? {
            builtInFolder.flatMap { NSSound(contentsOf: $0.appendingPathComponent(name + ".wav"), byReference: false) }
        }
        var sound: NSSound?
        if s.alarmSound == custom {
            sound = customURL(s.alarmCustomFile).flatMap { NSSound(contentsOf: $0, byReference: false) }
        } else if builtIn.contains(s.alarmSound) {
            sound = own(s.alarmSound)
        } else {
            sound = NSSound(named: NSSound.Name(s.alarmSound))
        }
        return sound ?? own(FocusSettings().alarmSound) ?? NSSound(named: NSSound.Name("Glass"))
    }

    /// Copies a sound into TimeCraft's folder, so it keeps working if the original is moved.
    /// Returns the name to keep in settings.
    static func install(_ source: URL) throws -> String {
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 50_000_000 else { throw FileError.tooBig }
        let bytes = try Data(contentsOf: source)
        guard let sound = NSSound(data: bytes), sound.duration > 0 else { throw FileError.notAudio }
        let fm = FileManager.default
        try fm.createDirectory(at: customFolder, withIntermediateDirectories: true)
        let name = source.lastPathComponent
        try bytes.write(to: customFolder.appendingPathComponent(name), options: .atomic)
        // Only the current sound is kept.
        for old in try fm.contentsOfDirectory(atPath: customFolder.path) where old != name {
            try? fm.removeItem(at: customFolder.appendingPathComponent(old))
        }
        return name
    }
}

/// Rings when a focus interval or break ends: plays the chosen sound, again and again if set,
/// and keeps a notice on screen, above other apps, until the person answers it.
final class FocusAlarm: ObservableObject {
    static let shared = FocusAlarm()
    /// True while the sound plays, or waits to play again.
    @Published private(set) var isRinging = false

    private var sound: NSSound?
    private var nextPlay: Timer?
    private var stopsAt = Date()
    private var panel: NSPanel?

    /// "Play once" still ends after this long, in case the file is a whole song.
    static let longestSinglePlay: TimeInterval = 60
    private static let gap: TimeInterval = 0.5

    func ring(title: String, body: String, settings: FocusSettings) {
        dismiss()
        play(settings, repeating: settings.alarmRepeatSeconds)
        showPanel(title: title, body: body)
    }

    /// Settings › Play: the sound once, without the notice.
    func preview(_ settings: FocusSettings) {
        silence()
        play(settings, repeating: 0)
    }

    /// Stops the sound and closes the notice.
    func dismiss() {
        silence()
        panel?.close()
        panel = nil
    }

    /// Stops the sound only.
    func silence() {
        nextPlay?.invalidate()
        nextPlay = nil
        sound?.stop()
        sound = nil
        if isRinging { isRinging = false }
    }

    private func play(_ settings: FocusSettings, repeating seconds: Int) {
        guard let s = AlarmSounds.load(settings) else { return }
        s.volume = Float(settings.alarmVolume)
        sound = s
        isRinging = true
        stopsAt = Date().addingTimeInterval(seconds > 0 ? TimeInterval(seconds) : Self.longestSinglePlay)
        playOnce(again: seconds > 0)
    }

    private func playOnce(again: Bool) {
        guard let s = sound else { return }
        s.stop()
        s.play()
        let left = stopsAt.timeIntervalSinceNow
        let length = max(0.1, s.duration)
        // A sound still playing at the limit is cut off there.
        let wait = min(again ? length + Self.gap : length, max(0.1, left))
        let t = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            guard let self else { return }
            if again && self.stopsAt.timeIntervalSinceNow > 0.1 { self.playOnce(again: true) } else { self.silence() }
        }
        RunLoop.main.add(t, forMode: .common)
        nextPlay = t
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

/// Settings › Focus › Sounds: which alarm, how loud and for how long.
struct AlarmSoundSettings: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var alarm = FocusAlarm.shared
    @State private var fileError: String?

    var body: some View {
        let f = store.data.settings.focus
        HStack {
            Picker("Alarm", selection: $store.data.settings.focus.alarmSound) {
                Section("TimeCraft") { ForEach(AlarmSounds.builtIn, id: \.self) { Text($0).tag($0) } }
                if let name = f.alarmCustomFile {
                    Section("My sound") { Text(name).tag(AlarmSounds.custom) }
                }
                Section("macOS (also used by other apps)") { ForEach(AlarmSounds.system, id: \.self) { Text($0).tag($0) } }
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
        Picker("Keep ringing", selection: $store.data.settings.focus.alarmRepeatSeconds) {
            ForEach(FocusSettings.alarmRepeatChoices, id: \.seconds) { Text($0.label).tag($0.seconds) }
        }
        Text("When an interval or break ends, a notice also stays on top of other apps until you close it. The alarm follows your Mac's volume, so it is silent while the Mac is muted.")
            .readingFont(-2).foregroundStyle(.secondary)
    }

    private func chooseFile() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.audio]
        open.message = "Choose a sound for the focus alarm. TimeCraft keeps its own copy."
        guard open.runModal() == .OK, let url = open.url else { return }
        do {
            alarm.silence()
            store.data.settings.focus.alarmCustomFile = try AlarmSounds.install(url)
            store.data.settings.focus.alarmSound = AlarmSounds.custom
            fileError = nil
        } catch {
            fileError = error.localizedDescription
        }
    }
}
