// The experimental smart field: a sentence describing the whole job, read on this Mac
// by Apple's on-device model (Foundation Models, macOS 26 with Apple Intelligence on).
// The model only fills in a JobRequest; applying it is plain, tested code.

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Settings the user described. Every field is optional: only what was said changes.
struct JobRequest: Equatable {
    var sheetName: String?
    var sheetWidth: Double?
    var sheetHeight: Double?
    var landscape: Bool?
    var itemPreset: String?
    var itemWidth: Double?
    var itemHeight: Double?
    var perSheet: Int?
    var copies: Int?
    var fillSheet: Bool?
    var bleed: Double?
    var gap: Double?
    var margin: Double?
    var cropMarks: String?

    /// Keeps only what the text actually mentions. The model sometimes fills in values
    /// nobody asked for (a gap, a margin, "1 copy"); a setting stays only when its word,
    /// or its number, is in the text.
    func grounded(in text: String) -> JobRequest {
        let t = " " + text.lowercased() + " "
        func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }
        func number(_ n: Int) -> Bool {
            t.range(of: "(^|[^0-9.])\(n)([^0-9.]|$)", options: .regularExpression) != nil
        }
        var r = JobRequest()
        if let n = sheetName, t.contains(n.lowercased()) { r.sheetName = n }
        if has("sheet", "paper", "page") { r.sheetWidth = sheetWidth; r.sheetHeight = sheetHeight }
        if has("landscape", "portrait") { r.landscape = landscape }
        if let n = itemPreset, t.contains(n.lowercased()) { r.itemPreset = n }
        let sizePattern = #"[0-9.]+\s*(mm|cm|in|inch|inches|")?\s*(x|×|by)\s*[0-9.]+"#
        if t.range(of: sizePattern, options: .regularExpression) != nil { r.itemWidth = itemWidth; r.itemHeight = itemHeight }
        if let n = perSheet, number(n), has("per sheet", "per page", " up", "on each", "on a sheet", "on one sheet") { r.perSheet = n }
        if let n = copies, number(n), n != r.perSheet { r.copies = n }
        if has("fill") { r.fillSheet = fillSheet }
        if has("bleed") { r.bleed = bleed }
        if has("gap", "spac", "apart", "between") { r.gap = gap }
        if has("margin") { r.margin = margin }
        if has("mark", "crop", "guillotine", "cross") { r.cropMarks = cropMarks }
        return r
    }

    /// Applies what is valid and returns a line per change, for showing the user.
    func apply(to project: inout Project, sheets: [SheetPreset], artwork: [ArtworkPreset], units: Units) -> [String] {
        var changes: [String] = []
        func find<T>(_ name: String?, in list: [T], _ key: (T) -> String) -> T? {
            guard let n = name?.trimmingCharacters(in: .whitespaces).lowercased(), !n.isEmpty else { return nil }
            return list.first { key($0).lowercased() == n } ?? list.first { n.contains(key($0).lowercased()) }
        }
        let size: ClosedRange<Double> = 1...5000

        if let p = find(sheetName, in: sheets, \.name) {
            project.sheet.size = .init(w: p.w, h: p.h, preset: p.name)
            changes.append("Sheet \(p.name)")
        } else if let w = sheetWidth, let h = sheetHeight, size.contains(w), size.contains(h) {
            project.sheet.size = .init(w: w, h: h, preset: nil)
            changes.append("Sheet \(units.format(w, h))")
        }
        if let l = landscape {
            project.sheet.orientation = l ? .landscape : .portrait
            changes.append(l ? "Landscape" : "Portrait")
        }
        if let w = itemWidth, let h = itemHeight, size.contains(w), size.contains(h) {
            SizePhrase.apply(.size(w: w, h: h, preset: nil, bleed: nil, bleedModel: nil), to: &project)
            changes.append("Size \(units.format(w, h))")
        } else if let p = find(itemPreset, in: artwork, \.name) {
            SizePhrase.apply(.size(w: p.w, h: p.h, preset: p.name, bleed: p.bleed, bleedModel: p.bleedModel), to: &project)
            changes.append("Size \(p.name) (\(units.format(p.w, p.h)))")
        } else if let n = perSheet, (1...5000).contains(n) {
            SizePhrase.apply(.perSheet(n), to: &project)
            changes.append("\(n) per sheet")
        }
        if let n = copies, (1...5000).contains(n) {
            SizePhrase.apply(.copies(n), to: &project)
            changes.append("\(n) \(n == 1 ? "copy" : "copies")")
        } else if fillSheet == true {
            SizePhrase.apply(.fill, to: &project)
            changes.append("Fill the sheet")
        }
        if let b = bleed, (0...100).contains(b) {
            project.grid.bleed = b
            changes.append("Bleed \(units.format(b))")
        }
        if let g = gap, (0...1000).contains(g) {
            project.spacing.gapX = g
            project.spacing.gapY = g
            changes.append("Gap \(units.format(g))")
        }
        if let m = margin, (0...1000).contains(m) {
            project.sheet.margin = m
            changes.append("Margin \(units.format(m))")
        }
        if let raw = cropMarks?.lowercased() {
            let preset: MarksPreset? =
                raw.contains("none") || raw.contains("no ") ? MarksPreset.none
                : raw.contains("guillotine") && raw.contains("cross") ? .guillotineCrosses
                : raw.contains("guillotine") || raw.contains("edge") ? .guillotine
                : raw.contains("cross") ? .crosses
                : raw.contains("every") || raw.contains("each") || raw.contains("card") ? .everyCard
                : nil
            if let preset {
                preset.apply(to: &project.marks)
                changes.append("Crop marks: \(preset.label)")
            }
        }
        return changes
    }
}

enum SmartField {
    /// UserDefaults key for the Settings switch.
    static let settingKey = "smartFieldEnabled"

    /// True when this Mac can run the on-device model now.
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// Reads a sentence into a JobRequest. Nil when the model isn't available.
    static func interpret(_ text: String) async throws -> JobRequest? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            let session = LanguageModelSession(instructions: """
                You read a short description of a print job for a tool that repeats artwork on sheets of paper \
                and adds crop marks. Fill in only what the description states; leave everything else empty. \
                Convert every length to millimetres (1 in = 25.4 mm, 1 cm = 10 mm). "Sheet" or "paper" is the \
                page printed on; "card", "sticker", "label" or "item" is the artwork repeated on it.
                """)
            let job = try await session.respond(to: text, generating: SmartJob.self).content
            return JobRequest(sheetName: job.sheetName, sheetWidth: job.sheetWidth, sheetHeight: job.sheetHeight,
                              landscape: job.orientation.map { $0.lowercased().contains("land") },
                              itemPreset: job.itemPreset, itemWidth: job.itemWidth, itemHeight: job.itemHeight,
                              perSheet: job.perSheet, copies: job.copies, fillSheet: job.fillSheet,
                              bleed: job.bleed, gap: job.gap, margin: job.margin, cropMarks: job.cropMarks).grounded(in: text)
        }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct SmartJob {
    @Guide(description: "Sheet (paper) size name if one is named, for example A4, A3, SRA3, US Letter")
    var sheetName: String?
    @Guide(description: "Sheet width in millimetres, only if given as numbers")
    var sheetWidth: Double?
    @Guide(description: "Sheet height in millimetres, only if given as numbers")
    var sheetHeight: Double?
    @Guide(description: "portrait or landscape, only if stated")
    var orientation: String?
    @Guide(description: "Artwork preset name if the item is named instead of measured, for example Business card")
    var itemPreset: String?
    @Guide(description: "Artwork (item) width in millimetres")
    var itemWidth: Double?
    @Guide(description: "Artwork (item) height in millimetres")
    var itemHeight: Double?
    @Guide(description: "How many items on each sheet, if stated as 'N per sheet' or 'N up'")
    var perSheet: Int?
    @Guide(description: "Total number of copies, if stated")
    var copies: Int?
    @Guide(description: "true only if the user asks to fill the sheet")
    var fillSheet: Bool?
    @Guide(description: "Bleed in millimetres")
    var bleed: Double?
    @Guide(description: "Gap between items in millimetres")
    var gap: Double?
    @Guide(description: "Margin around the sheet in millimetres")
    var margin: Double?
    @Guide(description: "Crop marks: none, guillotine, every card, or crosses")
    var cropMarks: String?
}
#endif
