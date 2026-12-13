import SwiftUI

// MARK: Tags

enum Tags {
    /// "Meeting, #research,  meeting" -> ["Meeting", "research"]. Commas separate tags, so a tag may contain spaces.
    static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in text.split(separator: ",") {
            var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while t.hasPrefix("#") { t.removeFirst() }
            t = t.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, seen.insert(t.lowercased()).inserted else { continue }
            out.append(t)
        }
        return out
    }

    static func text(_ tags: [String]) -> String { tags.joined(separator: ", ") }
}

extension Store {
    /// The entry's own tags plus its task's tags.
    func tags(for e: TimeEntry) -> [String] {
        Tags.parse(Tags.text(e.tags + (task(e.taskID)?.tags ?? [])))
    }

    /// Every tag in use, sorted.
    var allTags: [String] {
        var seen = [String: String]()
        for t in data.tasks { for tag in t.tags { seen[tag.lowercased()] = seen[tag.lowercased()] ?? tag } }
        for e in data.entries { for tag in e.tags { seen[tag.lowercased()] = seen[tag.lowercased()] ?? tag } }
        return seen.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// Edits a tag list as comma-separated text. The text is kept as typed; the list follows it.
struct TagField: View {
    var title = "Tags"
    @Binding var tags: [String]
    @State private var text = ""
    @State private var loaded = false
    var body: some View {
        TextField(title, text: $text, prompt: Text("meeting, research"))
            .help("Separate tags with commas")
            .onAppear { if !loaded { text = Tags.text(tags); loaded = true } }
            .onChange(of: text) { tags = Tags.parse(text) }
    }
}

// MARK: Smart search

/// Search text with optional operators, all combined with AND:
///   words             match note, task, project, client and tags (and diary where offered)
///   "two words"       exact phrase
///   -word             exclude
///   #tag              has this tag
///   project:x  client:x  task:x   (or p: c: t:)  name contains x
///   >1h  <30m  >=1.5h             duration
///   is:billed is:paid is:unbilled is:running is:billable is:nonbillable
///   has:diary has:note has:tags
///   rating:4  rating>=3            self-rated focus at least
struct SmartQuery: Equatable {
    var words: [String] = []
    var excluded: [String] = []
    var tags: [String] = []
    var project: [String] = []
    var client: [String] = []
    var task: [String] = []
    var minSeconds: TimeInterval?
    var maxSeconds: TimeInterval?
    var flags: Set<String> = []
    var has: Set<String> = []
    var minRating: Int?

    static let help = """
    Words search notes, tasks, projects, clients and tags. Combine with:
    #tag · project:name · client:name · task:name · "exact phrase" · -exclude
    >1h · <30m · is:billed · is:paid · is:unbilled · is:running · has:diary · has:note · rating:4
    """

    var isEmpty: Bool { self == SmartQuery() }

    init() {}

    init(_ text: String) {
        for token in SmartQuery.tokenize(text) {
            let lower = token.lowercased()
            func value(after prefixes: [String]) -> String? {
                for p in prefixes where lower.hasPrefix(p) {
                    let v = String(token.dropFirst(p.count))
                    return v.isEmpty ? nil : v
                }
                return nil
            }
            if token.hasPrefix("#"), token.count > 1 {
                tags.append(String(token.dropFirst()))
            } else if token.hasPrefix("-"), token.count > 1 {
                excluded.append(String(token.dropFirst()))
            } else if let v = value(after: ["project:", "p:"]) {
                project.append(v)
            } else if let v = value(after: ["client:", "c:"]) {
                client.append(v)
            } else if let v = value(after: ["task:", "t:"]) {
                task.append(v)
            } else if let v = value(after: ["is:"]) {
                flags.insert(v.lowercased())
            } else if let v = value(after: ["has:"]) {
                has.insert(v.lowercased())
            } else if let v = value(after: ["rating>=", "rating:", "rating>"]) , let n = Int(v) {
                minRating = lower.hasPrefix("rating>") && !lower.hasPrefix("rating>=") ? n + 1 : n
            } else if let d = SmartQuery.durationBound(lower) {
                if d.min { minSeconds = d.seconds } else { maxSeconds = d.seconds }
            } else {
                words.append(token)
            }
        }
    }

    /// Splits on spaces, keeping "quoted phrases" together.
    static func tokenize(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        for ch in text {
            if ch == "\"" || ch == "“" || ch == "”" {
                quoted.toggle()
            } else if ch.isWhitespace && !quoted {
                if !current.isEmpty { out.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// ">1h", ">=90m", "<1.5h", "<45" (minutes) -> bound in seconds.
    static func durationBound(_ token: String) -> (min: Bool, seconds: TimeInterval)? {
        var t = Substring(token)
        let isMin: Bool
        if t.hasPrefix(">=") { isMin = true; t = t.dropFirst(2) }
        else if t.hasPrefix("<=") { isMin = false; t = t.dropFirst(2) }
        else if t.hasPrefix(">") { isMin = true; t = t.dropFirst() }
        else if t.hasPrefix("<") { isMin = false; t = t.dropFirst() }
        else { return nil }
        var unit: Double = 60
        if t.hasSuffix("h") { unit = 3600; t = t.dropLast() }
        else if t.hasSuffix("min") { t = t.dropLast(3) }
        else if t.hasSuffix("m") { t = t.dropLast() }
        guard let n = Double(t), n >= 0 else { return nil }
        return (isMin, n * unit)
    }
}

extension Store {
    func matches(_ e: TimeEntry, _ q: SmartQuery, includeDiary: Bool = false) -> Bool {
        if q.isEmpty { return true }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        func has(_ text: String, _ needle: String) -> Bool { text.range(of: needle, options: opts) != nil }
        let t = task(e.taskID)
        let p = project(t?.projectID)
        let c = client(p?.clientID)
        let entryTags = tags(for: e)
        var haystack = [e.note, t?.name ?? "", p?.name ?? "", c?.name ?? ""] + entryTags
        if includeDiary { haystack.append(e.diary) }
        let text = haystack.joined(separator: "\n")

        for w in q.words where !has(text, w) { return false }
        for w in q.excluded where has(text, w) { return false }
        for tag in q.tags where !entryTags.contains(where: { $0.compare(tag, options: opts) == .orderedSame }) { return false }
        for v in q.project where !has(p?.name ?? "", v) { return false }
        for v in q.client where !has(c?.name ?? "", v) { return false }
        for v in q.task where !has(t?.name ?? "", v) { return false }
        let seconds = duration(e)
        if let m = q.minSeconds, seconds < m { return false }
        if let m = q.maxSeconds, seconds > m { return false }
        for f in q.flags {
            switch f {
            case "billed": if !e.billed { return false }
            case "paid": if !e.paid { return false }
            case "unbilled", "open": if e.billed || e.paid { return false }
            case "running": if !e.isRunning { return false }
            case "billable": if !(t?.billable ?? false) { return false }
            case "nonbillable", "non-billable": if t?.billable ?? false { return false }
            default: break
            }
        }
        for h in q.has {
            switch h {
            case "diary": if e.diary.isEmpty { return false }
            case "note", "notes": if e.note.isEmpty { return false }
            case "tag", "tags": if entryTags.isEmpty { return false }
            case "rating": if e.rating == nil { return false }
            default: break
            }
        }
        if let r = q.minRating, (e.rating ?? 0) < r { return false }
        return true
    }
}

/// The search box used above entry lists. Its tooltip lists the operators.
struct SmartSearchField: View {
    @Binding var text: String
    var prompt = "Search (#tag, project:, >1h, is:billed …)"
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search", text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .accessibilityLabel("Search entries")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
        .help(SmartQuery.help)
    }
}
