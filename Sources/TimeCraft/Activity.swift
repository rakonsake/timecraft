import Foundation
import Combine

/// Keeps macOS App Nap from pausing TimeCraft while it has work that must happen on time:
/// a running timer or focus session (the end alarm and the automatic stop), and folder sync
/// (the 15-second check for other Macs' changes). Measured in 0.8.1: with App Nap, a
/// background copy sometimes did not pick up another Mac's change for 4+ minutes.
/// The system may still sleep when idle; this only stops TimeCraft's timers being throttled.
enum AppActivity {
    private static var tokens: [String: NSObjectProtocol] = [:]

    static func hold(_ key: String, _ on: Bool, reason: String) {
        if on, tokens[key] == nil {
            tokens[key] = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: reason)
        } else if !on, let token = tokens.removeValue(forKey: key) {
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    static var held: [String] { tokens.keys.sorted() }

    private static var subscriptions = Set<AnyCancellable>()

    /// Call once at launch.
    static func watch() {
        Store.shared.$data
            .map { $0.entries.contains { $0.end == nil } }
            .removeDuplicates()
            .sink { hold("timer", $0, reason: "Recording time") }
            .store(in: &subscriptions)
        FocusEngine.shared.$phase
            .map { $0 != nil }
            .removeDuplicates()
            .sink { hold("focus", $0, reason: "Focus session") }
            .store(in: &subscriptions)
        SyncEngine.shared.$folderURL
            .map { $0 != nil }
            .removeDuplicates()
            .sink { hold("sync", $0, reason: "Folder sync") }
            .store(in: &subscriptions)
    }
}
