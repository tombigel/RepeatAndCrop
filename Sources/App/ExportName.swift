// Suggested file names, made from the artwork's names: Save names an untitled project
// after its artwork ("Card front and Card back"); Export adds the date
// ("Card front and Card back 2026-12-03"), or the date and time when a file of that
// name is already there. Pure (no AppKit), so the tests call it directly.

import Foundation

enum ExportName {
    /// The longest one artwork's name may be, and the whole name before the date.
    static let maxPart = 40
    static let maxBase = 80

    /// The name from the artwork's names, in project order: one name, "A and B", or
    /// "A and 3 more". Nil when there is no artwork with a usable name.
    static func base(artworkNames: [String]) -> String? {
        var names: [String] = []
        for raw in artworkNames {
            let n = trim(clean(dropExtension(raw)), to: maxPart)
            if !n.isEmpty, !names.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { names.append(n) }
        }
        guard let first = names.first else { return nil }
        if names.count == 1 { return first }
        if names.count == 2 {
            let both = "\(first) and \(names[1])"
            if both.count <= maxBase { return both }
        }
        return trim("\(first) and \(names.count - 1) more", to: maxBase)
    }

    /// Save: the artwork's names (nil keeps the system's "Untitled").
    static func save(artworkNames: [String]) -> String? { base(artworkNames: artworkNames) }

    /// Export, without the extension: a saved project's name, else the artwork's names,
    /// else "Sheets"; then the date, or the date and time when `exists` says the
    /// date-only name is taken.
    static func export(projectName: String?, artworkNames: [String], date: Date = Date(),
                       timeZone: TimeZone = .current, exists: (String) -> Bool = { _ in false }) -> String {
        let saved = projectName.map { trim(clean($0), to: maxBase) }.flatMap { $0.isEmpty ? nil : $0 }
        let name = saved ?? base(artworkNames: artworkNames) ?? "Sheets"
        let day = "\(name) \(stamp(date, "yyyy-MM-dd", timeZone))"
        return exists(day) ? "\(name) \(stamp(date, "yyyy-MM-dd HH.mm", timeZone))" : day
    }

    // MARK: - Pieces

    private static let artworkExtensions: Set<String> = ["jpg", "jpeg", "png", "pdf", "svg", "tif", "tiff", "heic", "webp"]

    static func dropExtension(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        return artworkExtensions.contains(ext) ? (name as NSString).deletingPathExtension : name
    }

    /// Safe in a file name: no "/" or ":", no control characters, no leading dots,
    /// single spaces, NFC.
    static func clean(_ name: String) -> String {
        var s = name.precomposedStringWithCanonicalMapping
        s = String(s.unicodeScalars.map { c -> Character in
            if c == "/" || c == ":" { return "-" }
            if CharacterSet.controlCharacters.contains(c) || CharacterSet.newlines.contains(c) { return " " }
            return Character(c)
        })
        s = s.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        while s.hasPrefix(".") || s.hasPrefix(" ") { s.removeFirst() }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// At most `limit` characters: cut at a space when one is past the middle, then drop
    /// trailing spaces and punctuation.
    static func trim(_ name: String, to limit: Int) -> String {
        guard name.count > limit else { return name }
        var cut = String(name.prefix(limit))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) >= limit / 2 {
            cut = String(cut[..<space])
        }
        return cut.trimmingCharacters(in: CharacterSet(charactersIn: " -_.,;&+(["))
    }

    private static func stamp(_ date: Date, _ format: String, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = format
        return f.string(from: date)
    }
}
