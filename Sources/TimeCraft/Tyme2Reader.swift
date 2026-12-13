import AppKit

/// Reads Tyme 2's data through its AppleScript dictionary, so no export file is needed.
/// macOS asks once whether TimeCraft may control Tyme 2. Nothing in Tyme 2 is changed.
enum Tyme2Reader {
    static let bundleID = "de.lgerckens.Tyme2"

    static var appURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            ?? ["/Applications/Tyme2.app", "/Applications/Tyme 2.app"].map { URL(fileURLWithPath: $0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var isInstalled: Bool { appURL != nil }

    struct ReadError: LocalizedError {
        let errorDescription: String?
    }

    /// The script writes one tab-separated line per session:
    /// category, project, task, start (epoch seconds), end (epoch seconds), billed, paid, note, rate
    static let script = """
    on epoch(d)
        return (d - (date "Thursday, 1 January 1970 at 00:00:00")) - (time to GMT)
    end epoch
    on clean(t)
        set AppleScript's text item delimiters to {tab, return, linefeed}
        set parts to text items of (t as text)
        set AppleScript's text item delimiters to " "
        set t to parts as text
        set AppleScript's text item delimiters to ""
        return t
    end clean
    set out to {}
    tell application id "\(bundleID)"
        repeat with c in categories
            set cName to my clean(name of c)
            repeat with p in projects of c
                set pName to my clean(name of p)
                set pRate to 0
                try
                    set pRate to default hourly rate of p
                end try
                repeat with t in tasks of p
                    set tName to my clean(name of t)
                    set tRate to pRate
                    try
                        set tRate to hourly rate of t
                    end try
                    repeat with r in taskRecords of t
                        try
                            set s to my epoch(timeStart of r)
                            set e to my epoch(timeEnd of r)
                            set b to billed of r
                            set pd to paid of r
                            set n to ""
                            try
                                set n to my clean(note of r)
                            end try
                            set end of out to cName & tab & pName & tab & tName & tab & (s as text) & tab & (e as text) & tab & (b as text) & tab & (pd as text) & tab & n & tab & (tRate as text)
                        end try
                    end repeat
                end repeat
            end repeat
        end repeat
    end tell
    set AppleScript's text item delimiters to linefeed
    return out as text
    """

    static func parse(_ text: String) -> [ImportRow] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 7,
                  let s = Double(f[3].replacingOccurrences(of: ",", with: ".")),
                  let e = Double(f[4].replacingOccurrences(of: ",", with: ".")), e >= s else { return nil }
            var r = ImportRow(start: Date(timeIntervalSince1970: s), end: Date(timeIntervalSince1970: e))
            r.client = f[0]
            r.project = f[1]
            r.task = f[2]
            r.billed = f[5] == "true"
            r.paid = f[6] == "true"
            r.note = f.count > 7 ? f[7] : ""
            if f.count > 8, let rate = Double(f[8].replacingOccurrences(of: ",", with: ".")), rate > 0 { r.hourlyRate = rate }
            return r
        }
    }

    /// Runs off the main thread; the completion runs on the main thread.
    static func read(completion: @escaping (Result<[ImportRow], Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            let result = NSAppleScript(source: script)?.executeAndReturnError(&error)
            DispatchQueue.main.async {
                if let error {
                    let msg = error[NSAppleScript.errorMessage] as? String ?? "Unknown error"
                    let code = error[NSAppleScript.errorNumber] as? Int ?? 0
                    let hint = code == -1743 ? " Allow TimeCraft to control Tyme 2 in System Settings › Privacy & Security › Automation." : ""
                    completion(.failure(ReadError(errorDescription: "Could not read Tyme 2: \(msg)\(hint)")))
                } else {
                    let rows = parse(result?.stringValue ?? "")
                    completion(rows.isEmpty
                               ? .failure(ReadError(errorDescription: "Tyme 2 returned no sessions."))
                               : .success(rows))
                }
            }
        }
    }
}
