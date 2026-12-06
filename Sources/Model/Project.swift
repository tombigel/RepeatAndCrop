// The project document (spec/SPEC.md §4, spec/schemas/project.schema.json).
// All lengths are millimeters; mark weight is points.

import Foundation

struct Project: Codable, Equatable {
    static let supportedAPIMajor = 1
    /// Largest project file we read (embedded artwork included), spec §13.
    static let maxFileBytes = 200 * 1024 * 1024

    var apiVersion: String
    var sheet: Sheet
    var spacing: Spacing
    var grid: Grid
    var copies: Copies
    var marks: Marks
    var artwork: [Artwork]
    var manual: Manual?
    /// §7.6: groups of pages, each with its own size, copies and artwork. nil = one layout.
    var pageGroups: [PageGroup]? = nil
    /// App hint: one group per artwork, kept in step with the artwork list.
    var pageGroupsByArtwork: Bool? = nil

    struct PageGroup: Codable, Equatable {
        var name: String?
        var grid: Grid
        var copies: Copies
        /// Artwork ids; nil = every artwork.
        var artwork: [String]?
    }

    /// The page groups in use (nil or empty means none).
    var groups: [PageGroup] { pageGroups ?? [] }

    struct Sheet: Codable, Equatable {
        var size: Size
        var orientation: Orientation
        var margin: Double
        /// `#RRGGBB` filling the printable area under the artwork (§9), or nil.
        var background: String? = nil
    }

    struct Size: Codable, Equatable {
        var w: Double
        var h: Double
        /// Label only (spec §11): which preset filled in the numbers.
        var preset: String?
    }

    enum Orientation: String, Codable { case portrait, landscape }

    struct Spacing: Codable, Equatable {
        var gapX: Double
        var gapY: Double
        var center: Bool
    }

    enum Sizing: String, Codable { case fixed, fitN, fitNMax }
    enum BleedModel: String, Codable { case inside, around }

    struct Grid: Codable, Equatable {
        var sizing: Sizing
        var w: Double
        var h: Double
        var preset: String?
        var perSheet: Int
        var bleed: Double
        var bleedModel: BleedModel
        var rotate: Bool
        /// §6: bleed per axis, keeping the size's proportions. Absent means false.
        var bleedProportional: Bool? = nil
        /// §6 *Effective turn*: turn artwork whose shape doesn't match its box. Absent means true.
        var autoTurn: Bool? = nil
    }

    struct Override: Codable, Equatable {
        var sizing: Sizing
        var w: Double
        var h: Double
        var preset: String?
        var perSheet: Int
        var bleed: Double
        var bleedModel: BleedModel
        var rotate: Bool
        var qty: Int
        var bleedProportional: Bool? = nil
        var autoTurn: Bool? = nil
    }

    enum CopiesMode: String, Codable { case auto, fill, exact }

    struct Copies: Codable, Equatable {
        var mode: CopiesMode
        var n: Int
    }

    enum MarkStyle: String, Codable { case item, edge }

    struct Marks: Codable, Equatable {
        struct Outer: Codable, Equatable {
            var enabled: Bool
            var style: MarkStyle
            var offset: Double
            var length: Double
        }
        struct Inner: Codable, Equatable {
            var enabled: Bool
            var size: Double
        }
        var outer: Outer
        var inner: Inner
        var weight: Double
        var color: String
        var outline: Bool
    }

    enum Fit: String, Codable { case cover, contain }

    struct Source: Codable, Equatable {
        var path: String?
        var page: Int?
        var data: String?
        var type: String?
    }

    struct Artwork: Codable, Equatable {
        var id: String
        var name: String
        var source: Source
        var fit: Fit
        var override: Override?
        /// This artwork's own number of copies (§7.3); only without an override.
        var copies: Int? = nil
        /// Clockwise turn of the artwork itself (§4): 0, 90, 180 or 270; nil = 0.
        var turn: Int? = nil

        /// `turn` as 0, 90, 180 or 270 (anything else counts as 0; `validate` refuses it).
        var quarterTurn: Int { [90, 180, 270].contains(turn ?? 0) ? turn! : 0 }
        /// Turned a quarter: the natural size's width and height swap.
        var isTurnedSideways: Bool { quarterTurn % 180 == 90 }
    }

    struct Manual: Codable, Equatable {
        var sheets: Int
        var items: [ManualItem]
    }

    struct ManualItem: Codable, Equatable {
        var artwork: String
        var sheet: Int
        var x: Double
        var y: Double
        var rotation: Int
    }
}

// MARK: - Loading and validation

struct ProjectError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

extension Project {
    static func load(from url: URL) throws -> Project {
        try loadWithEntries(from: url).project
    }

    /// The project and, for a package (§4), its archive entries.
    static func loadWithEntries(from url: URL) throws -> (project: Project, entries: [String: Data]) {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        // Only regular files (a FIFO or device would read without end), within the limit.
        guard (attributes[.type] as? FileAttributeType) == .typeRegular else { throw ProjectError(message: "not a regular file") }
        if let size = attributes[.size] as? NSNumber, size.intValue > ProjectPackage.maxTotalBytes {
            throw ProjectError(message: "file is larger than 1 GB")
        }
        let data = try Data(contentsOf: url)
        if ProjectPackage.isPackage(data) {
            do { return try ProjectPackage.read(data) } catch let e as ProjectPackage.Failure { throw ProjectError(message: e.message) }
        }
        guard data.count <= maxFileBytes else { throw ProjectError(message: "file is larger than \(maxFileBytes / 1024 / 1024) MB") }
        return (try decode(data), [:])
    }

    static func decode(_ data: Data) throws -> Project {
        let project: Project
        do {
            project = try JSONDecoder().decode(Project.self, from: data)
        } catch let error as DecodingError {
            throw ProjectError(message: "not a valid project file (\(describe(error)))")
        }
        let problems = project.validationErrors()
        if !problems.isEmpty {
            throw ProjectError(message: problems.joined(separator: "; "))
        }
        return project
    }

    /// Checks the rules the JSON structure alone can't express (spec §4, §5 `validate`).
    func validationErrors() -> [String] {
        var errors: [String] = []

        let major = apiVersion.split(separator: ".").first.flatMap { Int($0) }
        if major != Project.supportedAPIMajor {
            errors.append("apiVersion \(apiVersion) is not supported (this app reads \(Project.supportedAPIMajor).x)")
        }

        func size(_ value: Double, _ name: String) {
            if !(value > 0 && value <= 5000) { errors.append("\(name) must be between 0 and 5000 mm") }
        }
        func length(_ value: Double, _ name: String) {
            if !(value >= 0 && value <= 5000) { errors.append("\(name) must be 0 to 5000 mm") }
        }
        func plainName(_ value: String?, _ what: String) {
            if let v = value, v.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                errors.append("\(what) has control characters")
            }
        }
        length(marks.outer.offset, "mark offset")
        length(marks.outer.length, "mark length")
        length(marks.inner.size, "cross size")

        size(sheet.size.w, "sheet width")
        size(sheet.size.h, "sheet height")
        length(sheet.margin, "margin")
        length(spacing.gapX, "gapX")
        length(spacing.gapY, "gapY")
        size(grid.w, "grid width")
        size(grid.h, "grid height")
        length(grid.bleed, "grid bleed")
        // §13 project limits: counts that drive loops are capped at 5,000.
        func count(_ v: Int, _ name: String, min lo: Int) {
            if !(lo...5000).contains(v) { errors.append("\(name) must be \(lo) to 5000") }
        }
        count(grid.perSheet, "grid perSheet", min: 1)
        count(copies.n, "copies n", min: 0)
        if !(marks.weight > 0 && marks.weight <= 10) { errors.append("mark weight must be between 0 and 10 pt") }
        if marks.color != "auto", marks.color.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) == nil {
            errors.append("mark color must look like #RRGGBB or be auto")
        }
        if let bg = sheet.background, bg.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) == nil {
            errors.append("sheet background must look like #RRGGBB")
        }

        if artwork.count > 1000 { errors.append("at most 1,000 artworks") }
        var ids = Set<String>()
        for art in artwork {
            if art.name.count > 256 { errors.append("artwork '\(art.id)' name is longer than 256 characters") }
            plainName(art.name, "artwork '\(art.id)' name")
            if art.id.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) == nil {
                errors.append("artwork id '\(art.id)' is not allowed")
            }
            if !ids.insert(art.id).inserted { errors.append("artwork id '\(art.id)' is used twice") }
            let hasPath = art.source.path != nil
            let hasData = art.source.data != nil && art.source.type != nil
            if hasPath == hasData { errors.append("artwork '\(art.id)' needs either source.path or source.data + type") }
            if let c = art.copies, !(0...5000).contains(c) { errors.append("artwork '\(art.id)' copies must be 0 to 5000") }
            if let t = art.turn, ![0, 90, 180, 270].contains(t) { errors.append("artwork '\(art.id)' turn must be 0, 90, 180 or 270") }
            if let o = art.override {
                size(o.w, "artwork '\(art.id)' width")
                size(o.h, "artwork '\(art.id)' height")
                length(o.bleed, "artwork '\(art.id)' bleed")
                count(o.perSheet, "artwork '\(art.id)' perSheet", min: 1)
                count(o.qty, "artwork '\(art.id)' qty", min: 0)
            }
        }

        if groups.count > 100 { errors.append("at most 100 page groups") }
        for (i, g) in groups.enumerated() {
            if (g.name?.count ?? 0) > 80 { errors.append("page group \(i + 1) name is longer than 80 characters") }
            plainName(g.name, "page group \(i + 1) name")
            size(g.grid.w, "page group \(i + 1) width")
            size(g.grid.h, "page group \(i + 1) height")
            length(g.grid.bleed, "page group \(i + 1) bleed")
            count(g.grid.perSheet, "page group \(i + 1) perSheet", min: 1)
            count(g.copies.n, "page group \(i + 1) copies n", min: 0)
            for id in g.artwork ?? [] where !ids.contains(id) { errors.append("page group \(i + 1) refers to unknown artwork '\(id)'") }
        }
        if !groups.isEmpty && manual != nil { errors.append("manual layout can't be used together with page groups") }
        if let manual = manual {
            count(manual.sheets, "manual sheets", min: 1)
            for item in manual.items {
                if !ids.contains(item.artwork) { errors.append("manual item refers to unknown artwork '\(item.artwork)'") }
                if item.rotation != 0 && item.rotation != 90 { errors.append("manual rotation must be 0 or 90") }
                if item.sheet < 0 || item.sheet >= manual.sheets { errors.append("manual item sheet \(item.sheet) is out of range") }
                if !(abs(item.x) <= 5000 && abs(item.y) <= 5000) { errors.append("manual item position must be within ±5000 mm") }
            }
        }
        return errors
    }

    private static func describe(_ error: DecodingError) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let keys = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }
            return keys.isEmpty ? "root" : keys.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context): return "missing '\(key.stringValue)' at \(path(context))"
        case .typeMismatch(_, let context): return "wrong type at \(path(context))"
        case .valueNotFound(_, let context): return "missing value at \(path(context))"
        case .dataCorrupted(let context): return "unreadable value at \(path(context))"
        @unknown default: return "unreadable"
        }
    }
}
