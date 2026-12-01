// Small shared controls: number fields with a stepper and arrow keys, in the
// display unit for lengths.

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

extension Units {
    /// One step of the stepper and the arrow keys, in mm: 1 mm, 0.1 in or 10 px.
    var stepMM: Double {
        switch unit {
        case .mm: return 1
        case .inch: return 2.54
        case .px: return 10 * 25.4 / dpi
        }
    }
}

/// A labelled length: shows the value in the display unit, reads a number with or
/// without a unit ("3", "3 mm", "0.12 in"), and steps with its arrows or the ↑ ↓ keys
/// (⇧ for 10 steps). Out-of-range input is ignored.
struct LengthField: View {
    let title: String
    @Binding var mm: Double
    var range: ClosedRange<Double> = 0...5000

    var body: some View {
        UnitsReader { units in
            SteppedField(title: title, value: $mm, range: range, step: units.stepMM,
                         show: { units.format($0) }, read: { units.parse($0) })
        }
    }
}

/// A labelled plain number (points, dpi, counts) with an optional suffix.
struct NumberField: View {
    let title: String
    @Binding var value: Double
    var suffix: String = ""
    var range: ClosedRange<Double>
    var step: Double = 1
    var digits = 2

    var body: some View {
        SteppedField(title: title, value: $value, range: range, step: step,
                     show: { suffix.isEmpty ? Units.trimmed($0, digits: digits) : "\(Units.trimmed($0, digits: digits)) \(suffix)" },
                     read: { text in
                         let digits = text.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." || $0 == "-" }
                         return Double(digits)
                     })
    }
}

/// A whole-number field (copies, items per sheet).
struct CountField: View {
    let title: String
    @Binding var value: Int
    var range: ClosedRange<Int>

    var body: some View {
        SteppedField(title: title,
                     value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
                     range: Double(range.lowerBound)...Double(range.upperBound), step: 1,
                     show: { "\(Int($0.rounded()))" }, read: { Double($0.filter(\.isNumber)) })
    }
}

private struct SteppedField: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let show: (Double) -> String
    let read: (String) -> Double?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, text: $text)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 88)
                    .focused($focused)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                    .onAppear { text = show(value) }
                    .onChange(of: value) { _, v in if !focused { text = show(v) } }
                    .onChange(of: show(value)) { _, s in if !focused { text = s } }
                    .onKeyPress(.upArrow, phases: [.down, .repeat]) { press in nudge(press.modifiers.contains(.shift) ? 10 : 1); return .handled }
                    .onKeyPress(.downArrow, phases: [.down, .repeat]) { press in nudge(press.modifiers.contains(.shift) ? -10 : -1); return .handled }
                    .accessibilityLabel(title)
                Stepper(title, onIncrement: { nudge(1) }, onDecrement: { nudge(-1) })
                    .labelsHidden()
                    .accessibilityHidden(true) // the field itself is adjustable with the arrow keys
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            nudge(direction == .increment ? 1 : -1)
        }
    }

    private func nudge(_ steps: Double) {
        if focused, let typed = read(text), range.contains(typed) { value = typed }
        // Snap to the step grid, then move.
        let snapped = (value / step).rounded() * step
        let next = min(range.upperBound, max(range.lowerBound, snapped + steps * step))
        value = (next * 1e6).rounded() / 1e6
        text = show(value)
    }

    private func commit() {
        if let v = read(text), range.contains(v), v != value { value = v }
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

/// Opaque popover background, readable in light and dark mode.
extension View {
    func popoverSurface() -> some View {
        background(Color(nsColor: .windowBackgroundColor))
    }
}
