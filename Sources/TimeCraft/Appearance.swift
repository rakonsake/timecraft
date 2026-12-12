import SwiftUI

private struct ReadingFont: ViewModifier {
    @AppStorage("readingSize") var size = 14
    @AppStorage("readingFamily") var family = "System"
    let offset: Int
    let bold: Bool
    let digits: Bool
    func body(content: Content) -> some View {
        let points = CGFloat(max(11, min(20, size) + offset))
        let base: Font = family == "System" ? .system(size: points) : .custom(family, fixedSize: points)
        let face = bold ? base.weight(.semibold) : base
        content.font(digits ? face.monospacedDigit() : face)
    }
}

extension View {
    func readingFont(_ offset: Int = 0, bold: Bool = false, digits: Bool = false) -> some View {
        modifier(ReadingFont(offset: offset, bold: bold, digits: digits))
    }
}

struct AppearanceSettings: View {
    @AppStorage("readingSize") var size = 14
    @AppStorage("readingFamily") var family = "System"
    var body: some View {
        Form {
            Picker("Text font", selection: $family) {
                Text("System").tag("System")
                ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) { Text($0).tag($0) }
            }
            Stepper("Text size · \(size) pt", value: $size, in: 13...20)
            Section("Preview") {
                Text("Project review").readingFont(2, bold: true)
                Text("Today · วันนี้ · 1 h 25 min").readingFont()
                Text("Session notes and details").readingFont(-2)
            }
            Button("Restore defaults") { size = 14; family = "System" }
            Text("Applies on this Mac. Some macOS controls and chart labels keep their system fonts.")
        }.formStyle(.grouped)
    }
}
