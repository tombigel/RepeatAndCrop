// Small shared controls: a length field in the display unit.

import SwiftUI

/// The display units from Settings, as a SwiftUI dependency.
struct UnitsReader<Content: View>: View {
    @AppStorage(Units.storageKey) private var unitRaw = LengthUnit.regionDefault.rawValue
    @AppStorage(Units.dpiKey) private var dpi = 300.0
    @ViewBuilder var content: (Units) -> Content
    var body: some View {
        content(Units(unit: LengthUnit(rawValue: unitRaw) ?? .mm, dpi: dpi > 0 ? dpi : 300))
    }
}

/// A labelled length: shows the value in the display unit and reads a number with or
/// without a unit ("3", "3 mm", "0.12 in"). Out-of-range input is ignored.
struct LengthField: View {
    let title: String
    @Binding var mm: Double
    var range: ClosedRange<Double> = 0...5000

    var body: some View {
        UnitsReader { units in
            LengthFieldBody(title: title, mm: $mm, range: range, units: units)
        }
    }
}

private struct LengthFieldBody: View {
    let title: String
    @Binding var mm: Double
    let range: ClosedRange<Double>
    let units: Units
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 96)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                .onAppear { text = units.format(mm) }
                .onChange(of: mm) { _, v in if !focused { text = units.format(v) } }
                .onChange(of: units) { _, u in text = u.format(mm) }
                .accessibilityLabel(title)
        }
    }

    private func commit() {
        if let v = units.parse(text), range.contains(v), v != mm { mm = v }
        text = units.format(mm)
    }
}

/// A labelled plain number (points, counts).
struct NumberField: View {
    let title: String
    @Binding var value: Double
    var suffix: String = ""
    var range: ClosedRange<Double>
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 96)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                .onAppear { text = show(value) }
                .onChange(of: value) { _, v in if !focused { text = show(v) } }
                .accessibilityLabel(title)
        }
    }

    private func show(_ v: Double) -> String {
        suffix.isEmpty ? Units.trimmed(v, digits: 2) : "\(Units.trimmed(v, digits: 2)) \(suffix)"
    }

    private func commit() {
        let digits = text.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." }
        if let v = Double(digits), range.contains(v), v != value { value = v }
        text = show(value)
    }
}

extension Color {
    /// "#RRGGBB" for the project file.
    var hex: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .black
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()), b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }

    init(hex: String) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
