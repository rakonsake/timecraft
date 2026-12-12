import Foundation
import SwiftUI
import AppKit
import Carbon
import UniformTypeIdentifiers

enum Formatting {
    static func duration(_ t: TimeInterval, format: TimeFormat, seconds: Bool = false) -> String {
        let total = Int(max(0, t).rounded(.down))
        switch format {
        case .hoursMinutes:
            let h = total / 3600
            let m = (total % 3600) / 60
            let s = total % 60
            return seconds ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", h, m)
        case .decimal:
            if seconds {
                let h = total / 3600
                let m = (total % 3600) / 60
                let s = total % 60
                return String(format: "%d:%02d:%02d", h, m, s)
            }
            return String(format: "%.2f h", max(0, t) / 3600)
        }
    }

    private static var moneyFormatters: [String: NumberFormatter] = [:]

    static func money(_ v: Double, currency: String) -> String {
        let code = currency.isEmpty ? "USD" : currency
        let f: NumberFormatter
        if let cached = moneyFormatters[code] {
            f = cached
        } else {
            f = NumberFormatter()
            f.numberStyle = .currency
            f.currencyCode = code
            moneyFormatters[code] = f
        }
        return f.string(from: NSNumber(value: v)) ?? String(format: "%.2f %@", v, code)
    }

    /// Parses "1:30", "1.5", "90m", "2h" into seconds.
    static func parseDuration(_ s: String) -> TimeInterval? {
        let str = s.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".")
        if str.isEmpty { return nil }
        if str.contains(":") {
            let parts = str.split(separator: ":").map { Double($0) ?? -1 }
            guard parts.count >= 2, parts.allSatisfy({ $0 >= 0 }) else { return nil }
            return parts[0] * 3600 + parts[1] * 60 + (parts.count > 2 ? parts[2] : 0)
        }
        if str.hasSuffix("m"), let v = Double(str.dropLast()) { return v * 60 }
        if str.hasSuffix("h"), let v = Double(str.dropLast()) { return v * 3600 }
        if let v = Double(str) { return v * 3600 }
        return nil
    }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        var v: UInt64 = 0
        if s.count != 6 || !Scanner(string: s).scanHexInt64(&v) { v = 0x3B82F6 }
        self.init(red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.systemBlue
        return String(format: "#%02X%02X%02X",
                      Int((ns.redComponent * 255).rounded()),
                      Int((ns.greenComponent * 255).rounded()),
                      Int((ns.blueComponent * 255).rounded()))
    }

    static let projectPresets = ["#3B82F6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#EC4899", "#14B8A6", "#64748B"]
}

/// One system-wide hotkey: Control-Option-Command-T starts/stops the last task.
final class HotKeyManager {
    static let shared = HotKeyManager()
    var action: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    static let displayString = "⌃⌥⌘T"

    func register() {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { HotKeyManager.shared.action?() }
            return noErr
        }, 1, &spec, nil, &handlerRef)
        let id = EventHotKeyID(signature: OSType(0x5443_4654), id: 1) // 'TCFT'
        RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(cmdKey | optionKey | controlKey), id,
                            GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let r = hotKeyRef { UnregisterEventHotKey(r); hotKeyRef = nil }
        if let h = handlerRef { RemoveEventHandler(h); handlerRef = nil }
    }
}

enum FileSaver {
    /// Returns true only when the file was actually written (false if cancelled or failed).
    @discardableResult
    static func save(_ data: Data, suggestedName: String, type: UTType) -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            Store.shared.lastError = "Export failed: \(error.localizedDescription)"
            return false
        }
    }
}

func confirm(_ title: String, _ message: String, button: String = "Delete") -> Bool {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = message
    a.alertStyle = .warning
    a.addButton(withTitle: button)
    a.addButton(withTitle: "Cancel")
    return a.runModal() == .alertFirstButtonReturn
}
