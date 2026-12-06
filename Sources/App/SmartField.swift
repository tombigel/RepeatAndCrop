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
    /// Bleed was asked for without a number: the usual bleed when there is none yet.
    var wantsBleed: Bool?
    /// The size includes the bleed (true) or the bleed is added around it (false).
    var bleedInside: Bool?
    /// "Keep proportions": the bleed is split so the item keeps its shape.
    var keepProportions: Bool?
    var fit: Project.Fit?
    /// Turn items 90° when more fit.
    var rotate: Bool?
    /// Turn artwork whose shape doesn't match its box (`grid.autoTurn`).
    var autoTurn: Bool?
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
        // Numbers come from the text, with its units, not from the model (which gets
        // conversions wrong); the model's numbers only say which setting a size is for.
        let stated = StatedLengths(t)
        var r = JobRequest()
        if let n = sheetName, t.contains(n.lowercased()) { r.sheetName = n }
        if has("landscape", "portrait") { r.landscape = landscape }
        if let n = itemPreset, t.contains(n.lowercased()) { r.itemPreset = n }
        var sizes = stated.sizes
        func take(_ w: Double?, _ h: Double?) -> (w: Double, h: Double)? {
            guard let w, let h, !sizes.isEmpty else { return nil }
            let i = sizes.firstIndex { $0.matches(w, h) } ?? (sizes.count == 1 ? 0 : nil)
            return i.map { sizes.remove(at: $0).mm }
        }
        if sheetWidth != nil, has("sheet", "paper", "page"), let s = take(sheetWidth, sheetHeight) { r.sheetWidth = s.w; r.sheetHeight = s.h }
        if let s = take(itemWidth, itemHeight) { r.itemWidth = s.w; r.itemHeight = s.h }
        if let n = perSheet, number(n), has("per sheet", "per page", " up", "on each", "on a sheet", "on one sheet") { r.perSheet = n }
        if let n = copies, number(n), n != r.perSheet { r.copies = n }
        if has("fill") { r.fillSheet = fillSheet }
        if has("bleed") {
            // A number the sentence gives; "add bleed" without one asks for the usual 3 mm.
            if let b = stated.length(near: ["bleed"]) { r.bleed = b } else if bleed != nil || !has("no bleed", "without bleed") { r.wantsBleed = true }
        }
        if has("around", "outside", "inside", "includ", "on top of", "finished size", "cut size", "trim size") { r.bleedInside = bleedInside }
        if has("proportion", "aspect", "ratio", "shape", "distort", "stretch") { r.keepProportions = keepProportions }
        if has("cover", "contain", "whole", "entire", "cropping", "don't crop", "do not crop", "not cropped", "uncropped") { r.fit = fit }
        if has("rotat", "turn", "90°", "90 degree", "sideways") { r.rotate = rotate }
        if has("match the box", "match its box", "match their box", "turn to match", "auto turn", "auto-turn", "artwork orientation", "match orientation", "match the orientation") { r.autoTurn = autoTurn }
        if gap != nil, let g = stated.length(near: ["gap", "spac", "apart"]) { r.gap = g }
        if margin != nil, let m = stated.length(near: ["margin"]) { r.margin = m }
        if has("mark", "guillotine", "cross", "cutter") { r.cropMarks = cropMarks }
        return r
    }

    /// Bleed for "add bleed" with no number.
    static let usualBleed = 3.0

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
        } else if wantsBleed == true, project.grid.bleed == 0 {
            project.grid.bleed = Self.usualBleed
            changes.append("Bleed \(units.format(Self.usualBleed)) (the usual amount; none was given)")
        }
        if let inside = bleedInside {
            project.bleedInside = inside
            changes.append(inside ? "Size includes bleed" : "Bleed added around the size")
        }
        if let keep = keepProportions {
            project.keepBleedProportions = keep
            changes.append(keep ? "Keep proportions" : "Don't keep proportions")
        }
        if let fit {
            project.fitAll = fit
            changes.append(fit == .contain ? "Fit: Contain (whole artwork)" : "Fit: Cover (fills the item)")
        }
        if let rotate {
            project.grid.rotate = rotate
            changes.append(rotate ? "Turn 90° when more fit" : "Don't turn items")
        }
        if let autoTurn {
            project.matchArtworkOrientation = autoTurn
            changes.append(autoTurn ? "Match artwork orientation" : "Don't match artwork orientation")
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

/// The sizes ("3.5 x 2 in", "85×55") and lengths ("1/8 inch", "3mm") a sentence states,
/// in mm. Lengths without a unit are mm.
struct StatedLengths {
    struct Size {
        let a: Double, b: Double, factor: Double
        var mm: (w: Double, h: Double) { (a * factor, b * factor) }
        /// Whether the model's w × h (whatever units it thought) is this size.
        func matches(_ w: Double, _ h: Double) -> Bool {
            func same(_ v: Double, _ n: Double) -> Bool { [n, n * factor, n * 10, n * 25.4].contains { abs($0 - v) < 0.06 } }
            return (same(w, a) && same(h, b)) || (same(w, b) && same(h, a))
        }
    }
    private(set) var sizes: [Size] = []
    private var lengths: [(mm: Double, at: Int)] = []
    private let text: String

    private static let num = #"([0-9]+(?:[.,][0-9]+)?(?:\s*/\s*[0-9]+)?)"#
    private static let unit = #"\s*(mm|cm|inches|inch|in(?![a-z])|"|”)?"#

    init(_ text: String) {
        self.text = text
        let ns = text as NSString
        var used: [NSRange] = []
        let sizeRx = try! NSRegularExpression(pattern: Self.num + Self.unit + #"\s*(?:x|×|by)\s*"# + Self.num + Self.unit)
        for m in sizeRx.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func g(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
            guard let a = Self.value(g(1)), let b = Self.value(g(3)) else { continue }
            sizes.append(Size(a: a, b: b, factor: Self.factor(g(4) ?? g(2))))
            used.append(m.range)
        }
        let lengthRx = try! NSRegularExpression(pattern: Self.num + Self.unit)
        for m in lengthRx.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard !used.contains(where: { NSIntersectionRange($0, m.range).length > 0 }),
                  let v = Self.value(ns.substring(with: m.range(at: 1))) else { continue }
            let u = m.range(at: 2).location == NSNotFound ? nil : ns.substring(with: m.range(at: 2))
            lengths.append((v * Self.factor(u), m.range.location))
        }
    }

    /// The length closest to one of the words (within 30 characters), in mm.
    func length(near words: [String]) -> Double? {
        let ns = text as NSString
        var best: (mm: Double, distance: Int)?
        for w in words {
            var search = NSRange(location: 0, length: ns.length)
            while true {
                let r = ns.range(of: w, range: search)
                if r.location == NSNotFound { break }
                for l in lengths {
                    let d = l.at < r.location ? r.location - l.at : l.at - (r.location + r.length)
                    if d >= 0, d <= 30, d < (best?.distance ?? .max) { best = (l.mm, d) }
                }
                search = NSRange(location: r.location + r.length, length: ns.length - r.location - r.length)
            }
        }
        return best?.mm
    }

    private static func value(_ s: String?) -> Double? {
        guard let s else { return nil }
        let parts = s.replacingOccurrences(of: ",", with: ".").split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let a = Double(parts[0]) else { return nil }
        if parts.count == 2 { guard let b = Double(parts[1]), b != 0 else { return nil }; return a / b }
        return a
    }

    private static func factor(_ unit: String?) -> Double {
        switch unit {
        case "cm": return 10
        case "in", "inch", "inches", "\"", "”": return 25.4
        default: return 1
        }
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
                and adds crop marks. Fill in every setting the description states, including ones it states in \
                its own words (see below); leave a setting empty only when the description doesn't mention it. \
                Convert every length to millimeters (1 in = 25.4 mm, 1 cm = 10 mm).
                Words the tool uses, and what people call them:
                - Sheet: the paper printed on ("paper", "page").
                - Item: the artwork repeated on the sheet ("card", "sticker", "label", "ticket", "photo").
                - Bleed: extra artwork past the cut line, so no white edge shows after cutting.
                - Size includes bleed: the item's size already contains the bleed. "Add the bleed around", \
                "bleed outside" or "the size is the finished (cut) size" means it does not.
                - Keep proportions: the bleed is larger on the longer side so the item with its bleed keeps \
                the item's shape. "Keep the aspect ratio", "keep the ratio", "keep the shape", "same proportions" \
                and "don't distort" all mean this.
                - Fit: Cover fills the item and may crop the artwork's edges; Contain shows the whole artwork \
                and never crops ("don't crop", "show all of it").
                - Turn 90°: items may be rotated when more fit on the sheet ("rotate", "turn sideways").
                - Match artwork orientation: artwork whose shape doesn't match its item (a portrait photo on a \
                landscape card) is turned so more of it shows ("auto turn").
                - Crop marks: none, guillotine (lines at the sheet edges), every card (marks at each item's \
                corners), or crosses (between items).
                """)
            // Greedy: the same sentence gives the same answer every time.
            let job = try await session.respond(to: text, generating: SmartJob.self,
                                                options: GenerationOptions(sampling: .greedy)).content
            return JobRequest(sheetName: job.sheetName, sheetWidth: job.sheetWidth, sheetHeight: job.sheetHeight,
                              landscape: job.orientation.map { $0.lowercased().contains("land") },
                              itemPreset: job.itemPreset, itemWidth: job.itemWidth, itemHeight: job.itemHeight,
                              perSheet: job.perSheet, copies: job.copies, fillSheet: job.fillSheet,
                              bleed: job.bleed, bleedInside: job.bleedInside, keepProportions: job.keepProportions,
                              fit: job.fit.flatMap { $0.lowercased().contains("contain") ? .contain : $0.lowercased().contains("cover") ? .cover : nil },
                              rotate: job.rotate, autoTurn: job.autoTurn, gap: job.gap, margin: job.margin, cropMarks: job.cropMarks).grounded(in: text)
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
    @Guide(description: "Sheet width in millimeters, only if given as numbers")
    var sheetWidth: Double?
    @Guide(description: "Sheet height in millimeters, only if given as numbers")
    var sheetHeight: Double?
    @Guide(description: "portrait or landscape, only if stated")
    var orientation: String?
    @Guide(description: "Artwork preset name if the item is named instead of measured, for example Business card")
    var itemPreset: String?
    @Guide(description: "Artwork (item) width in millimeters")
    var itemWidth: Double?
    @Guide(description: "Artwork (item) height in millimeters")
    var itemHeight: Double?
    @Guide(description: "How many items on each sheet, if stated as 'N per sheet' or 'N up'")
    var perSheet: Int?
    @Guide(description: "Total number of copies, if stated")
    var copies: Int?
    @Guide(description: "true only if the user asks to fill the sheet")
    var fillSheet: Bool?
    @Guide(description: "Bleed in millimeters")
    var bleed: Double?
    @Guide(description: "true if the item size already includes the bleed, false if the bleed is added around the size; only if stated")
    var bleedInside: Bool?
    @Guide(description: "true if the user wants to keep proportions, the aspect ratio or the shape (all the same thing), false if they say not to; only if stated")
    var keepProportions: Bool?
    @Guide(description: "cover (fill the item, may crop the artwork) or contain (whole artwork, no cropping), only if stated")
    var fit: String?
    @Guide(description: "true if items may be turned 90°, false if the user says not to rotate them; only if stated")
    var rotate: Bool?
    @Guide(description: "true if artwork may be turned to match its item's shape, false if the user says not to; only if stated")
    var autoTurn: Bool?
    @Guide(description: "Gap between items in millimeters")
    var gap: Double?
    @Guide(description: "Margin around the sheet in millimeters")
    var margin: Double?
    @Guide(description: "Crop marks: none, guillotine, every card, or crosses")
    var cropMarks: String?
}
#endif
