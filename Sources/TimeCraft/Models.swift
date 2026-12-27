import Foundation

enum RoundingMethod: String, Codable, CaseIterable, Identifiable {
    case none, down, up, nearest
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "No rounding"
        case .down: return "Round down"
        case .up: return "Round up"
        case .nearest: return "Round to nearest"
        }
    }
}

enum TimeFormat: String, Codable, CaseIterable, Identifiable {
    case hoursMinutes, decimal
    var id: String { rawValue }
    var label: String {
        switch self {
        case .hoursMinutes: return "Hours:Minutes (8:02)"
        case .decimal: return "Decimal (8.03 h)"
        }
    }
}

struct Client: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var notes: String = ""
    /// Set when the client belongs to a team (see TEAM_FORMAT.md). Never stored in data.json.
    var teamID: UUID?
}

struct Project: Identifiable, Codable, Hashable {
    var id = UUID()
    var clientID: UUID?
    var name: String
    var colorHex: String = "#3B82F6"
    var defaultHourlyRate: Double = 0
    var defaultRoundingMinutes: Int = 0
    var defaultRoundingMethod: RoundingMethod = .none
    var plannedHours: Double?
    var plannedBudget: Double?
    var startDate: Date?
    var dueDate: Date?
    var notes: String = ""
    var archived: Bool = false
    var createdAt: Date = Date()
    /// Set when the project belongs to a team. Team projects, their tasks and entries live in
    /// Support/teams/<teamID>/ and never in data.json or the personal sync folder.
    var teamID: UUID?
}

struct TaskItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var projectID: UUID
    var name: String
    var billable: Bool = true
    /// nil = use the project's default hourly rate
    var hourlyRate: Double?
    /// nil = use the project's default rounding
    var roundingMethod: RoundingMethod?
    var roundingMinutes: Int?
    var plannedHours: Double?
    var dueDate: Date?
    var completed: Bool = false
    var notes: String = ""
    var createdAt: Date = Date()
    /// How many focus intervals you expect this task to take (optional).
    var estimatedIntervals: Int?
    /// Free labels such as "meeting" or "research". Entries inherit their task's tags.
    var tags: [String] = []
    /// Focus preset this task starts with (nil = the preset chosen when starting).
    var focusPresetID: UUID?

    init(id: UUID = UUID(), projectID: UUID, name: String, billable: Bool = true) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.billable = billable
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        projectID = try c.decode(UUID.self, forKey: .projectID)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        billable = try c.decodeIfPresent(Bool.self, forKey: .billable) ?? true
        hourlyRate = try c.decodeIfPresent(Double.self, forKey: .hourlyRate)
        roundingMethod = try c.decodeIfPresent(RoundingMethod.self, forKey: .roundingMethod)
        roundingMinutes = try c.decodeIfPresent(Int.self, forKey: .roundingMinutes)
        plannedHours = try c.decodeIfPresent(Double.self, forKey: .plannedHours)
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        estimatedIntervals = try c.decodeIfPresent(Int.self, forKey: .estimatedIntervals)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        focusPresetID = try c.decodeIfPresent(UUID.self, forKey: .focusPresetID)
    }
}

struct TimeEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var taskID: UUID
    var start: Date
    /// nil while the timer is running
    var end: Date?
    var note: String = ""
    var billed: Bool = false
    var paid: Bool = false
    /// Private work-diary text. Never exported.
    var diary: String = ""
    /// Self-rated focus, 1-5. nil = not rated.
    var rating: Int?
    /// Labels for this session only; the task's tags apply as well.
    var tags: [String] = []
    /// Team entries only: who logged the time and in which job role.
    var memberID: UUID?
    var roleID: UUID?

    private enum CodingKeys: String, CodingKey {
        case id, taskID, start, end, note, billed, paid, diary, rating, tags, memberID, roleID
    }
    var reportSeconds: TimeInterval?
    var isRunning: Bool { end == nil }

    init(id: UUID = UUID(), taskID: UUID, start: Date, end: Date?, note: String = "") {
        self.id = id
        self.taskID = taskID
        self.start = start
        self.end = end
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        taskID = try c.decode(UUID.self, forKey: .taskID)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        billed = try c.decodeIfPresent(Bool.self, forKey: .billed) ?? false
        paid = try c.decodeIfPresent(Bool.self, forKey: .paid) ?? false
        diary = try c.decodeIfPresent(String.self, forKey: .diary) ?? ""
        rating = try c.decodeIfPresent(Int.self, forKey: .rating)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        memberID = try c.decodeIfPresent(UUID.self, forKey: .memberID)
        roleID = try c.decodeIfPresent(UUID.self, forKey: .roleID)
    }

    func rawDuration(now: Date = Date()) -> TimeInterval {
        max(0, (end ?? now).timeIntervalSince(start))
    }

    static func manual(taskID: UUID) -> TimeEntry {
        let now = Date()
        let cal = Calendar.current
        let minute = cal.component(.minute, from: now)
        let end = cal.date(bySetting: .second, value: 0, of: now)?.addingTimeInterval(-Double(minute % 5) * 60) ?? now
        return TimeEntry(taskID: taskID, start: end.addingTimeInterval(-3600), end: end)
    }
}

struct AppSettings: Codable, Equatable {
    var allowSimultaneousTimers = false
    /// 0 = never stop for idle
    var idleTimeoutMinutes = 0
    var menuShowRunningTime = true
    var menuShowDailyTotal = false
    var menuShowTaskName = false
    var currencyCode = Locale.current.currency?.identifier ?? "USD"
    var timeFormat: TimeFormat = .hoursMinutes
    var workingDayHours: Double = 8
    /// Entries shorter than this (seconds) are discarded when a timer stops. 0 = keep all.
    var ignoreShorterThanSeconds = 0
    var hotkeyEnabled = true
    var showRevenue = true
    var focus = FocusSettings()
    var diaryPrompt: DiaryPromptMode = .always

    init() {}

    // Tolerant decoding so new settings never break an old data file.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.defaults
        allowSimultaneousTimers = try c.decodeIfPresent(Bool.self, forKey: .allowSimultaneousTimers) ?? d.allowSimultaneousTimers
        idleTimeoutMinutes = try c.decodeIfPresent(Int.self, forKey: .idleTimeoutMinutes) ?? d.idleTimeoutMinutes
        menuShowRunningTime = try c.decodeIfPresent(Bool.self, forKey: .menuShowRunningTime) ?? d.menuShowRunningTime
        menuShowDailyTotal = try c.decodeIfPresent(Bool.self, forKey: .menuShowDailyTotal) ?? d.menuShowDailyTotal
        menuShowTaskName = try c.decodeIfPresent(Bool.self, forKey: .menuShowTaskName) ?? d.menuShowTaskName
        currencyCode = try c.decodeIfPresent(String.self, forKey: .currencyCode) ?? d.currencyCode
        timeFormat = try c.decodeIfPresent(TimeFormat.self, forKey: .timeFormat) ?? d.timeFormat
        workingDayHours = try c.decodeIfPresent(Double.self, forKey: .workingDayHours) ?? d.workingDayHours
        ignoreShorterThanSeconds = try c.decodeIfPresent(Int.self, forKey: .ignoreShorterThanSeconds) ?? d.ignoreShorterThanSeconds
        hotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .hotkeyEnabled) ?? d.hotkeyEnabled
        showRevenue = try c.decodeIfPresent(Bool.self, forKey: .showRevenue) ?? d.showRevenue
        focus = try c.decodeIfPresent(FocusSettings.self, forKey: .focus) ?? d.focus
        diaryPrompt = try c.decodeIfPresent(DiaryPromptMode.self, forKey: .diaryPrompt) ?? d.diaryPrompt
    }

    static let defaults = AppSettings()
}

struct AppData: Codable {
    var version = 1
    var clients: [Client] = []
    var projects: [Project] = []
    var tasks: [TaskItem] = []
    var entries: [TimeEntry] = []
    var settings = AppSettings()
    var lastTaskID: UUID?
    var focusIntervals: [FocusInterval] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        clients = try c.decodeIfPresent([Client].self, forKey: .clients) ?? []
        projects = try c.decodeIfPresent([Project].self, forKey: .projects) ?? []
        tasks = try c.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
        entries = try c.decodeIfPresent([TimeEntry].self, forKey: .entries) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        lastTaskID = try c.decodeIfPresent(UUID.self, forKey: .lastTaskID)
        focusIntervals = try c.decodeIfPresent([FocusInterval].self, forKey: .focusIntervals) ?? []
    }
}

enum Rounding {
    static func apply(_ t: TimeInterval, minutes: Int, method: RoundingMethod) -> TimeInterval {
        guard minutes > 0, method != .none else { return t }
        let unit = Double(minutes * 60)
        let q = t / unit
        switch method {
        case .none: return t
        case .down: return floor(q) * unit
        case .up: return ceil(q) * unit
        case .nearest: return q.rounded() * unit
        }
    }
}

// MARK: Focus sessions

enum FocusPhase: String, Codable, CaseIterable {
    case work, shortBreak, longBreak

    var title: String {
        switch self {
        case .work: return "Focus"
        case .shortBreak: return "Short break"
        case .longBreak: return "Long break"
        }
    }

    var icon: String {
        switch self {
        case .work: return "brain.head.profile"
        case .shortBreak: return "cup.and.saucer"
        case .longBreak: return "figure.walk"
        }
    }
}

struct FocusInterval: Identifiable, Codable, Hashable {
    var id = UUID()
    var taskID: UUID?
    var phase: FocusPhase
    var start: Date
    var end: Date
    /// false when skipped or stopped early
    var completed: Bool
    /// Time entries recorded during this interval (one per resume after a pause).
    var entryIDs: [UUID] = []
    /// Times a distracting app was opened during this work interval.
    var distractions = 0

    init(id: UUID = UUID(), taskID: UUID?, phase: FocusPhase, start: Date, end: Date, completed: Bool, entryIDs: [UUID] = [], distractions: Int = 0) {
        self.id = id
        self.taskID = taskID
        self.phase = phase
        self.start = start
        self.end = end
        self.completed = completed
        self.entryIDs = entryIDs
        self.distractions = distractions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        taskID = try c.decodeIfPresent(UUID.self, forKey: .taskID)
        phase = try c.decodeIfPresent(FocusPhase.self, forKey: .phase) ?? .work
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end) ?? start
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        entryIDs = try c.decodeIfPresent([UUID].self, forKey: .entryIDs) ?? []
        distractions = try c.decodeIfPresent(Int.self, forKey: .distractions) ?? 0
    }
}

struct FocusPreset: Identifiable, Codable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var workMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15
    var intervalsBeforeLongBreak = 4

    var summary: String { "\(workMinutes)/\(shortBreakMinutes) min" }

    static func defaults(work: Int = 25, short: Int = 5, long: Int = 15, every: Int = 4) -> [FocusPreset] {
        [FocusPreset(name: "Pomodoro", workMinutes: work, shortBreakMinutes: short, longBreakMinutes: long, intervalsBeforeLongBreak: every),
         FocusPreset(name: "Deep work", workMinutes: 50, shortBreakMinutes: 10, longBreakMinutes: 20, intervalsBeforeLongBreak: 3)]
    }
}

struct FocusSettings: Codable, Equatable {
    /// Named interval settings you pick from when starting a timer.
    var presets: [FocusPreset] = FocusPreset.defaults()
    var selectedPresetID: UUID?
    /// When on, pressing play on a task starts a focus session with the selected preset.
    var enabled = true
    var focusOnStart = false
    // Legacy single-preset values (v0.2); kept only to migrate into the first preset.
    var workMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15
    var intervalsBeforeLongBreak = 4
    var dailyTarget = 8
    var autoStartBreaks = true
    var autoStartWork = false
    /// A name from AlarmSounds, or AlarmSounds.custom for `alarmCustomFile`.
    var alarmSound = "Glass"
    /// File name in the Sounds folder beside data.json.
    var alarmCustomFile: String?
    /// How long the alarm rings, and the time from one strike of the sound to the next.
    var alarmSeconds = 2
    var alarmInterval: Double = 0.5
    var alarmUntilStopped = false
    var alarmVolume: Double = 1
    var tickingEnabled = false
    var tickingVolume: Double = 0.15
    var tickDuringBreaks = false
    var showNotifications = true
    /// Apps that count as distractions during focus (bundle identifiers).
    var distractingApps: [String] = []
    /// What happens when one opens during a work interval.
    var distractionAction: DistractionAction = .warn

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FocusSettings()
        workMinutes = try c.decodeIfPresent(Int.self, forKey: .workMinutes) ?? d.workMinutes
        shortBreakMinutes = try c.decodeIfPresent(Int.self, forKey: .shortBreakMinutes) ?? d.shortBreakMinutes
        longBreakMinutes = try c.decodeIfPresent(Int.self, forKey: .longBreakMinutes) ?? d.longBreakMinutes
        intervalsBeforeLongBreak = try c.decodeIfPresent(Int.self, forKey: .intervalsBeforeLongBreak) ?? d.intervalsBeforeLongBreak
        dailyTarget = try c.decodeIfPresent(Int.self, forKey: .dailyTarget) ?? d.dailyTarget
        autoStartBreaks = try c.decodeIfPresent(Bool.self, forKey: .autoStartBreaks) ?? d.autoStartBreaks
        autoStartWork = try c.decodeIfPresent(Bool.self, forKey: .autoStartWork) ?? d.autoStartWork
        alarmSound = try c.decodeIfPresent(String.self, forKey: .alarmSound) ?? d.alarmSound
        alarmCustomFile = try c.decodeIfPresent(String.self, forKey: .alarmCustomFile)
        alarmVolume = try c.decodeIfPresent(Double.self, forKey: .alarmVolume) ?? d.alarmVolume
        if let seconds = try c.decodeIfPresent(Int.self, forKey: .alarmSeconds) {
            alarmSeconds = seconds
        } else if alarmVolume == 0.8 {
            // Saved before 0.10.1, when the default volume was 80 %: move to the new default.
            // Changing it back afterwards sticks.
            alarmVolume = d.alarmVolume
        }
        alarmInterval = try c.decodeIfPresent(Double.self, forKey: .alarmInterval) ?? d.alarmInterval
        alarmUntilStopped = try c.decodeIfPresent(Bool.self, forKey: .alarmUntilStopped) ?? d.alarmUntilStopped
        tickingEnabled = try c.decodeIfPresent(Bool.self, forKey: .tickingEnabled) ?? d.tickingEnabled
        tickingVolume = try c.decodeIfPresent(Double.self, forKey: .tickingVolume) ?? d.tickingVolume
        tickDuringBreaks = try c.decodeIfPresent(Bool.self, forKey: .tickDuringBreaks) ?? d.tickDuringBreaks
        showNotifications = try c.decodeIfPresent(Bool.self, forKey: .showNotifications) ?? d.showNotifications
        let decodedPresets = try c.decodeIfPresent([FocusPreset].self, forKey: .presets) ?? []
        presets = decodedPresets.isEmpty
            ? FocusPreset.defaults(work: workMinutes, short: shortBreakMinutes, long: longBreakMinutes, every: intervalsBeforeLongBreak)
            : decodedPresets
        selectedPresetID = try c.decodeIfPresent(UUID.self, forKey: .selectedPresetID)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        focusOnStart = try c.decodeIfPresent(Bool.self, forKey: .focusOnStart) ?? d.focusOnStart
        distractingApps = try c.decodeIfPresent([String].self, forKey: .distractingApps) ?? []
        distractionAction = try c.decodeIfPresent(DistractionAction.self, forKey: .distractionAction) ?? .warn
    }

    var selectedPreset: FocusPreset {
        presets.first { $0.id == selectedPresetID } ?? presets.first ?? FocusPreset(name: "Pomodoro")
    }

    func preset(_ id: UUID?) -> FocusPreset {
        presets.first { $0.id == id } ?? selectedPreset
    }

    static let alarmIntervals: [Double] = [0.3, 0.5, 0.75, 1, 1.5, 2]
}

enum DistractionAction: String, Codable, CaseIterable, Identifiable {
    case off, warn, hide
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Do nothing"
        case .warn: return "Warn me"
        case .hide: return "Warn me and hide the app"
        }
    }
}

enum DiaryPromptMode: String, Codable, CaseIterable, Identifiable {
    case always, over5, over15, never
    var id: String { rawValue }
    var label: String {
        switch self {
        case .always: return "After every recording"
        case .over5: return "For recordings over 5 minutes"
        case .over15: return "For recordings over 15 minutes"
        case .never: return "Never"
        }
    }
    var minimumSeconds: TimeInterval? {
        switch self {
        case .always: return 0
        case .over5: return 300
        case .over15: return 900
        case .never: return nil
        }
    }
}
