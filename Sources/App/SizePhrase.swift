// The "Size and count" field (UX direction, decision 1): one field that reads short
// phrases such as "85 × 55", "8 per sheet", "40 copies", "fill" or a preset name.
// A fixed parser: the same text always means the same thing.

import Foundation

enum SizePhrase {
    enum Meaning: Equatable {
        /// A fixed artwork size in mm.
        case size(w: Double, h: Double, preset: String?, bleed: Double?, bleedModel: Project.BleedModel?)
        /// As large as fits, n on each sheet.
        case perSheet(Int)
        /// Exactly n copies of each artwork.
        case copies(Int)
        /// Fill the sheet.
        case fill
    }

    struct Suggestion: Equatable, Identifiable {
        var title: String
        var detail: String
        var meaning: Meaning
        var id: String { title }
    }

    private static let perSheetWords = ["per sheet", "per page", "up", "/sheet"]
    private static let copyWords = ["copies", "copy", "pcs"]

    /// What `text` means, or nil when it isn't one of the accepted forms.
    static func parse(_ text: String, units: Units, presets: [ArtworkPreset]) -> Meaning? {
        let s = normalise(text)
        guard !s.isEmpty else { return nil }
        if s == "fill" || s == "fill the sheet" || s == "fill sheet" { return .fill }
        if let (n, rest) = leadingInt(s) {
            if perSheetWords.contains(rest), (1...5000).contains(n) { return .perSheet(n) }
            if copyWords.contains(rest), (0...5000).contains(n) { return .copies(n) }
        }
        if let size = parseSize(s, units: units) { return .size(w: size.0, h: size.1, preset: nil, bleed: nil, bleedModel: nil) }
        if let p = presets.first(where: { normalise($0.name) == s }) {
            return .size(w: p.w, h: p.h, preset: p.name, bleed: p.bleed, bleedModel: p.bleedModel)
        }
        return nil
    }

    /// Suggestions for what has been typed so far; the forms the field accepts when empty.
    static func suggestions(_ text: String, units: Units, presets: [ArtworkPreset]) -> [Suggestion] {
        let s = normalise(text)
        var out: [Suggestion] = []
        if s.isEmpty {
            let example = units.format(85, 55)
            return [
                Suggestion(title: example.replacingOccurrences(of: " \(units.unit.label)", with: ""), detail: "a fixed size in \(units.unit.label)",
                           meaning: .size(w: 85, h: 55, preset: nil, bleed: nil, bleedModel: nil)),
                Suggestion(title: "8 per sheet", detail: "as large as fits, 8 on each sheet", meaning: .perSheet(8)),
                Suggestion(title: "40 copies", detail: "as many sheets as 40 need", meaning: .copies(40)),
                Suggestion(title: "fill", detail: "fill the sheet", meaning: .fill),
            ]
        }
        if let (n, rest) = leadingInt(s) {
            if "copies".hasPrefix(rest), (0...5000).contains(n) {
                out.append(Suggestion(title: "\(n) copies", detail: "as many sheets as \(n) need", meaning: .copies(n)))
            }
            if "per sheet".hasPrefix(rest), (1...5000).contains(n) {
                out.append(Suggestion(title: "\(n) per sheet", detail: "scale to fit \(n) on each sheet", meaning: .perSheet(n)))
            }
        }
        if let size = parseSize(s, units: units) {
            out.append(Suggestion(title: units.format(size.0, size.1), detail: "a fixed size",
                                  meaning: .size(w: size.0, h: size.1, preset: nil, bleed: nil, bleedModel: nil)))
        }
        if "fill the sheet".hasPrefix(s) {
            out.append(Suggestion(title: "fill", detail: "fill the sheet", meaning: .fill))
        }
        for p in presets where normalise(p.name).contains(s) {
            out.append(Suggestion(title: p.name, detail: units.format(p.w, p.h),
                                  meaning: .size(w: p.w, h: p.h, preset: p.name, bleed: p.bleed, bleedModel: p.bleedModel)))
        }
        return Array(out.prefix(8))
    }

    /// Applies a meaning to the shared settings.
    static func apply(_ meaning: Meaning, to project: inout Project) {
        switch meaning {
        case let .size(w, h, preset, bleed, bleedModel):
            project.grid.sizing = .fixed
            project.grid.w = w
            project.grid.h = h
            project.grid.preset = preset
            if let bleed { project.grid.bleed = bleed }
            if let bleedModel { project.grid.bleedModel = bleedModel }
        case let .perSheet(n):
            project.grid.sizing = .fitN
            project.grid.perSheet = n
            project.grid.preset = nil
        case let .copies(n):
            project.copies = .init(mode: .exact, n: n)
        case .fill:
            project.copies = .init(mode: .fill, n: project.copies.n)
        }
    }

    /// What the field shows for the current settings, e.g. "85 × 55 mm · fill the sheet".
    static func describe(_ project: Project, units: Units) -> String {
        let g = project.grid
        let size: String
        switch g.sizing {
        case .fixed: size = g.preset ?? units.format(g.w, g.h)
        case .fitN, .fitNMax: size = "\(g.perSheet) per sheet"
        }
        let shared = project.artwork.filter { $0.override == nil && $0.copies == nil }.count
        let count: String
        switch project.copies.mode {
        case .fill: count = "fill the sheet"
        case .exact: count = "\(project.copies.n) \(project.copies.n == 1 ? "copy" : "copies")"
        case .auto: count = shared <= 1 ? "fill the sheet" : "1 of each"
        }
        return g.sizing == .fixed ? "\(size) · \(count)" : size
    }

    // MARK: - Helpers

    static func normalise(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "×", with: "x")
            .replacingOccurrences(of: "*", with: "x")
            .split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }

    private static func leadingInt(_ s: String) -> (Int, String)? {
        guard let r = s.range(of: #"^[0-9]+"#, options: .regularExpression), let n = Int(s[r]) else { return nil }
        let rest = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !rest.contains(where: { $0.isNumber }) else { return nil }
        return (n, rest)
    }

    /// "85x55", "85 x 55 mm", "3.5x2in": a size in mm, each side 0 < v ≤ 5000.
    private static func parseSize(_ s: String, units: Units) -> (Double, Double)? {
        let number = #"([0-9]*\.?[0-9]+)"#
        guard let re = try? NSRegularExpression(pattern: "^\(number) ?x ?\(number) ?(mm|cm|in|px)?$"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let a = Range(m.range(at: 1), in: s), let b = Range(m.range(at: 2), in: s),
              let w = Double(s[a]), let h = Double(s[b]) else { return nil }
        let unit = Range(m.range(at: 3), in: s).map { String(s[$0]) } ?? ""
        guard let wmm = units.parse("\(w)\(unit)"), let hmm = units.parse("\(h)\(unit)"),
              wmm > 0, hmm > 0, wmm <= 5000, hmm <= 5000 else { return nil }
        return (wmm, hmm)
    }
}
