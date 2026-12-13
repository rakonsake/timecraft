import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers

/// Watches which app comes to the front during a focus work interval. When it is on your
/// list of distracting apps, TimeCraft counts it and warns you (and can hide the app).
/// This is a nudge, not a block: blocking apps or websites needs system extensions that
/// require Apple's developer program.
final class DistractionGuard {
    static let shared = DistractionGuard()
    private var observer: NSObjectProtocol?
    private var lastWarned: [String: Date] = [:]

    func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.check(app)
        }
    }

    private func check(_ app: NSRunningApplication) {
        let settings = Store.shared.data.settings.focus
        guard settings.enabled, settings.distractionAction != .off,
              let id = app.bundleIdentifier, settings.distractingApps.contains(id),
              FocusEngine.shared.isWorking else { return }
        FocusEngine.shared.noteDistraction()
        // One warning per app per minute, so switching back and forth does not nag.
        if let last = lastWarned[id], Date().timeIntervalSince(last) < 60 { return }
        lastWarned[id] = Date()
        let name = app.localizedName ?? id
        let remaining = countdownString(FocusEngine.shared.remaining())
        if settings.distractionAction == .hide {
            app.hide()
            NSApp.activate(ignoringOtherApps: true)
        }
        DistractionToast.show("\(name) is on your distraction list", "\(remaining) left in this focus interval." + (settings.distractionAction == .hide ? " TimeCraft hid it." : ""))
    }

    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func appIcon(_ bundleID: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}

/// A small floating notice near the top of the screen that fades after a few seconds.
enum DistractionToast {
    private static var panel: NSPanel?

    static func show(_ title: String, _ detail: String) {
        panel?.close()
        let view = VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: "hand.raised.fill").font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        let host = NSHostingController(rootView: view)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 80),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.contentViewController = host
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .statusBar
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let screen = NSScreen.main {
            let size = host.view.fittingSize
            p.setFrame(NSRect(x: screen.visibleFrame.midX - size.width / 2,
                              y: screen.visibleFrame.maxY - size.height - 12,
                              width: size.width, height: size.height), display: true)
        }
        p.orderFrontRegardless()
        panel = p
        NSAccessibility.post(element: p, notification: .announcementRequested,
                             userInfo: [.announcement: "\(title). \(detail)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak p] in
            if panel === p { p?.close(); panel = nil }
        }
    }
}

/// Settings › Focus: the distracting-apps list.
struct DistractionSettings: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Section("Distractions") {
            Picker("When a distracting app opens during focus", selection: $store.data.settings.focus.distractionAction) {
                ForEach(DistractionAction.allCases) { a in Text(a.label).tag(a) }
            }
            ForEach(store.data.settings.focus.distractingApps, id: \.self) { id in
                HStack {
                    if let icon = DistractionGuard.appIcon(id) { Image(nsImage: icon).resizable().frame(width: 18, height: 18).accessibilityHidden(true) }
                    Text(DistractionGuard.appName(id))
                    Spacer()
                    Button("Remove") { store.data.settings.focus.distractingApps.removeAll { $0 == id } }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(DistractionGuard.appName(id))")
                }
            }
            HStack {
                Button("Add App…") { addApps() }
                Menu("Add Running App") {
                    ForEach(NSWorkspace.shared.runningApplications
                        .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
                        .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }, id: \.processIdentifier) { app in
                        if let id = app.bundleIdentifier, !store.data.settings.focus.distractingApps.contains(id) {
                            Button(app.localizedName ?? id) { store.data.settings.focus.distractingApps.append(id) }
                        }
                    }
                }
                .fixedSize()
            }
            Text("TimeCraft counts each time one of these apps comes to the front during a focus interval. Focus Insights shows the counts. Websites cannot be watched without a browser extension.")
                .readingFont(-2).foregroundStyle(.secondary)
        }
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !store.data.settings.focus.distractingApps.contains(id) {
                store.data.settings.focus.distractingApps.append(id)
            }
        }
    }
}

// MARK: Focus insights

struct FocusStats {
    let started: Int
    let completed: Int
    let focusedSeconds: TimeInterval
    let distractions: Int
    let byHour: [Int: TimeInterval]       // hour of day -> focused seconds
    let byWeekday: [Int: TimeInterval]    // 1 = Sunday … 7 = Saturday
    let streak: Int                       // days in a row reaching the daily target, up to today
    let ratedWithFocus: Double?           // average rating of sessions recorded in focus
    let ratedWithout: Double?

    var completionRate: Double { started == 0 ? 0 : Double(completed) / Double(started) }

    /// `onlyEntries` limits the figures to focus intervals that recorded one of these sessions,
    /// so a report filtered to a client, project, task, tag or search counts only its own focus.
    /// The target streak always covers all work, as the daily target does.
    init(store: Store, interval: DateInterval?, onlyEntries: Set<UUID>? = nil) {
        let cal = Calendar.current
        let work = store.data.focusIntervals.filter { f in
            f.phase == .work && (interval.map { $0.contains(f.start) } ?? true)
                && (onlyEntries.map { !$0.isDisjoint(with: f.entryIDs) } ?? true)
        }
        started = work.count
        completed = work.filter(\.completed).count
        focusedSeconds = work.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        distractions = work.reduce(0) { $0 + $1.distractions }
        var h = [Int: TimeInterval](), w = [Int: TimeInterval]()
        for f in work {
            h[cal.component(.hour, from: f.start), default: 0] += f.end.timeIntervalSince(f.start)
            w[cal.component(.weekday, from: f.start), default: 0] += f.end.timeIntervalSince(f.start)
        }
        byHour = h
        byWeekday = w
        let target = max(1, store.data.settings.focus.dailyTarget)
        var day = cal.startOfDay(for: Date())
        var s = 0
        // Today counts once reached; an unfinished today does not break the streak.
        if store.completedFocusCount(on: day) >= target { s += 1 }
        day = cal.date(byAdding: .day, value: -1, to: day) ?? day
        while store.completedFocusCount(on: day) >= target, s < 3650 {
            s += 1
            day = cal.date(byAdding: .day, value: -1, to: day) ?? day
        }
        streak = s
        let focusEntryIDs = Set(store.data.focusIntervals.flatMap(\.entryIDs))
        let rated = store.data.entries.filter { e in
            e.rating != nil && (interval.map { $0.contains(e.start) } ?? true) && (onlyEntries?.contains(e.id) ?? true)
        }
        func avg(_ xs: [TimeEntry]) -> Double? { xs.isEmpty ? nil : Double(xs.reduce(0) { $0 + ($1.rating ?? 0) }) / Double(xs.count) }
        ratedWithFocus = avg(rated.filter { focusEntryIDs.contains($0.id) })
        ratedWithout = avg(rated.filter { !focusEntryIDs.contains($0.id) })
    }
}

struct FocusInsights: View {
    @EnvironmentObject var store: Store
    let interval: DateInterval?
    var onlyEntries: Set<UUID>? = nil

    var body: some View {
        let s = FocusStats(store: store, interval: interval, onlyEntries: onlyEntries)
        VStack(alignment: .leading, spacing: 12) {
            Text("Focus insights").readingFont(1, bold: true)
            if s.started == 0 {
                Text("No focus intervals in this period yet.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                    Tile(title: "Focused time", value: store.fmt(s.focusedSeconds))
                    Tile(title: "Intervals completed", value: "\(s.completed) of \(s.started)")
                    Tile(title: "Completion rate", value: "\(Int((s.completionRate * 100).rounded())) %")
                    Tile(title: "Distractions", value: "\(s.distractions)")
                    Tile(title: "Target streak", value: "\(s.streak) \(s.streak == 1 ? "day" : "days")")
                    if let a = s.ratedWithFocus { Tile(title: "Rating in focus", value: String(format: "%.1f ★", a)) }
                    if let b = s.ratedWithout { Tile(title: "Rating without", value: String(format: "%.1f ★", b)) }
                }
                Text("When you focus best (by hour)").readingFont(0, bold: true)
                Chart {
                    ForEach(0..<24, id: \.self) { hour in
                        BarMark(x: .value("Hour", hour), y: .value("Minutes", (s.byHour[hour] ?? 0) / 60))
                            .foregroundStyle(Color.orange.gradient)
                    }
                }
                .chartXScale(domain: 0...23)
                .chartXAxis { AxisMarks(values: [0, 6, 9, 12, 15, 18, 21]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0):00") } } }
                .chartYAxisLabel("min")
                .frame(height: 140)
                .accessibilityLabel("Focused minutes by hour of day")
                Text("By weekday").readingFont(0, bold: true)
                let names = Calendar.current.shortWeekdaySymbols
                Chart {
                    ForEach(1...7, id: \.self) { d in
                        BarMark(x: .value("Day", names[d - 1]), y: .value("Minutes", (s.byWeekday[d] ?? 0) / 60))
                            .foregroundStyle(Color.teal.gradient)
                    }
                }
                .chartYAxisLabel("min")
                .frame(height: 120)
                .accessibilityLabel("Focused minutes by weekday")
            }
        }
    }
}
