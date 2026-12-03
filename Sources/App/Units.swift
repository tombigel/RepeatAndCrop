// Display units for lengths (UX direction: mm or in from the region, px at a chosen
// dpi). Display only: the project always stores millimeters.

import Foundation

enum LengthUnit: String, CaseIterable, Identifiable {
    case mm
    case inch = "in"
    case px

    var id: String { rawValue }
    var label: String { rawValue }

    /// mm or in, from the region's measurement system.
    static var regionDefault: LengthUnit {
        Locale.current.measurementSystem == .us ? .inch : .mm
    }
}

struct Units: Equatable {
    var unit: LengthUnit
    /// Pixels per inch used when lengths show in px.
    var dpi: Double

    static let storageKey = "lengthUnit"
    static let dpiKey = "pixelDPI"

    /// The units chosen in Settings.
    static var current: Units {
        let d = UserDefaults.standard
        let unit = d.string(forKey: storageKey).flatMap(LengthUnit.init(rawValue:)) ?? .regionDefault
        let dpi = d.double(forKey: dpiKey)
        return Units(unit: unit, dpi: dpi > 0 ? dpi : 300)
    }

    /// Millimeters in one `unit`.
    func mmPer(_ unit: LengthUnit) -> Double {
        switch unit {
        case .mm: return 1
        case .inch: return 25.4
        case .px: return 25.4 / dpi
        }
    }

    /// A length in mm shown in the display unit, with its unit.
    func format(_ mm: Double, withUnit: Bool = true) -> String {
        let v = mm / mmPer(unit)
        let digits = unit == .px ? 0 : unit == .inch ? 3 : 2
        let text = Units.trimmed(v, digits: digits)
        return withUnit ? "\(text) \(unit.label)" : text
    }

    /// A size in mm shown as "w × h unit".
    func format(_ w: Double, _ h: Double) -> String {
        "\(format(w, withUnit: false)) × \(format(h, withUnit: false)) \(unit.label)"
    }

    /// Reads a length typed by the user: a number with an optional unit (mm, cm, in,
    /// ″ or ", pt, px). No unit means the display unit. Nil when it can't be read.
    func parse(_ text: String) -> Double? {
        let s = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".")
        guard let m = s.range(of: #"^[0-9]*\.?[0-9]+"#, options: .regularExpression), let v = Double(s[m]) else { return nil }
        let rest = s[m.upperBound...].trimmingCharacters(in: .whitespaces)
        let factor: Double
        switch rest {
        case "": factor = mmPer(unit)
        case "mm": factor = 1
        case "cm": factor = 10
        case "in", "″", "\"", "inch", "inches": factor = 25.4
        case "pt": factor = 25.4 / 72
        case "px": factor = 25.4 / dpi
        default: return nil
        }
        let mm = v * factor
        return mm.isFinite ? mm : nil
    }

    static func trimmed(_ v: Double, digits: Int) -> String {
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }
}
