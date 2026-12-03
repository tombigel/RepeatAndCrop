// Presets module (spec/SPEC.md §11). Outside the core: the UI and the CLI turn a
// preset name into numbers before calling the core.

import Foundation

struct SheetPreset: Codable, Equatable {
    enum Group: String, Codable { case paper, photo, large }
    var name: String
    var w: Double
    var h: Double
    /// Built-ins only: how lists group them (§11).
    var group: Group? = nil
}

struct ArtworkPreset: Codable, Equatable {
    var name: String
    var w: Double
    var h: Double
    var bleed: Double?
    var bleedModel: Project.BleedModel?
}

/// A layout preset's settings (§11): the project's layout fields, without artwork.
struct LayoutSettings: Codable, Equatable {
    var sheet: Project.Sheet
    var spacing: Project.Spacing
    var grid: Project.Grid
    var copies: Project.Copies
    var marks: Project.Marks

    init(sheet: Project.Sheet, spacing: Project.Spacing, grid: Project.Grid, copies: Project.Copies, marks: Project.Marks) {
        (self.sheet, self.spacing, self.grid, self.copies, self.marks) = (sheet, spacing, grid, copies, marks)
    }

    /// The project's own fields (§11 Save).
    init(_ p: Project) { self.init(sheet: p.sheet, spacing: p.spacing, grid: p.grid, copies: p.copies, marks: p.marks) }

    /// An empty project with these settings: for checking them, and for editing them
    /// with the same controls as a project.
    var project: Project {
        var p = LayoutCommand.defaultProject(art: [])
        (p.sheet, p.spacing, p.grid, p.copies, p.marks) = (sheet, spacing, grid, copies, marks)
        return p
    }
}

struct LayoutPreset: Codable, Equatable {
    var name: String
    var layout: LayoutSettings
}

/// Any JSON value, kept as it is: the presets file's `app` preferences of other apps.
enum JSONValue: Codable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    var string: String? { if case .string(let s) = self { return s }; return nil }
    var number: Double? { if case .number(let n) = self { return n }; return nil }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }

    /// Deepest nesting of arrays and objects in JSON bytes (outside strings), so deep
    /// input is refused before a recursive decode.
    static func depth(_ data: Data) -> Int {
        var depth = 0, deepest = 0, inString = false, escaped = false
        for b in data {
            if inString {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }
                continue
            }
            switch b {
            case 0x22: inString = true
            case 0x5B, 0x7B: depth += 1; deepest = max(deepest, depth)
            case 0x5D, 0x7D: depth -= 1
            default: break
            }
        }
        return deepest
    }
}

/// The presets file format (spec/schemas/presets.schema.json).
struct PresetsFile: Codable, Equatable {
    struct Hidden: Codable, Equatable {
        var sheets: [String]?
        var artwork: [String]?
    }
    var apiVersion: String = "1.0"
    var sheets: [SheetPreset] = []
    var artwork: [ArtworkPreset] = []
    var hidden: Hidden?
    /// Favorite preset names, in the order they were marked (§11).
    var favorites: Hidden?
    /// Layout presets and the one new projects start from (§11).
    var layouts: [LayoutPreset]?
    var defaultLayout: String?
    /// Each app's own preferences (§11); this app reads only `mac` and keeps the rest.
    var app: [String: JSONValue]?

    static let maxBytes = 1024 * 1024
    static let maxLayouts = 200

    static func decode(_ data: Data) throws -> PresetsFile {
        guard data.count <= maxBytes else { throw ProjectError(message: "presets file is larger than 1 MB") }
        guard JSONValue.depth(data) <= 32 else { throw ProjectError(message: "not a valid presets file (nested too deeply)") }
        let file: PresetsFile
        do { file = try JSONDecoder().decode(PresetsFile.self, from: data) } catch {
            throw ProjectError(message: "not a valid presets file")
        }
        let major = file.apiVersion.split(separator: ".").first.flatMap { Int($0) }
        guard major == Project.supportedAPIMajor else {
            throw ProjectError(message: "presets apiVersion \(file.apiVersion) is not supported")
        }
        for (name, w, h) in file.sheets.map({ ($0.name, $0.w, $0.h) }) + file.artwork.map({ ($0.name, $0.w, $0.h) }) {
            try Presets.checkName(name)
            try Presets.checkSize(w, h)
        }
        if file.artwork.contains(where: { ($0.bleed ?? 0) < 0 }) { throw ProjectError(message: "preset bleed must be 0 or more") }
        let layouts = file.layouts ?? []
        guard layouts.count <= maxLayouts else { throw ProjectError(message: "at most \(maxLayouts) layouts") }
        for l in layouts { try Presets.check(layout: l) }
        if let d = file.defaultLayout { try Presets.checkName(d) }
        if let app = file.app, app.count > 16 { throw ProjectError(message: "not a valid presets file (too many app entries)") }
        return file
    }

    enum CodingKeys: String, CodingKey { case apiVersion, sheets, artwork, hidden, favorites, layouts, defaultLayout, app }
    /// `favorites` was `favourites` before 1.0 (§11): read from older files, never written.
    private enum OldKeys: String, CodingKey { case favourites }

    init(apiVersion: String = "1.0", sheets: [SheetPreset] = [], artwork: [ArtworkPreset] = [], hidden: Hidden? = nil,
         favorites: Hidden? = nil, layouts: [LayoutPreset]? = nil, defaultLayout: String? = nil, app: [String: JSONValue]? = nil) {
        self.apiVersion = apiVersion; self.sheets = sheets; self.artwork = artwork; self.hidden = hidden
        self.favorites = favorites; self.layouts = layouts; self.defaultLayout = defaultLayout; self.app = app
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiVersion = try c.decode(String.self, forKey: .apiVersion)
        sheets = try c.decode([SheetPreset].self, forKey: .sheets)
        artwork = try c.decode([ArtworkPreset].self, forKey: .artwork)
        hidden = try c.decodeIfPresent(Hidden.self, forKey: .hidden)
        favorites = try c.decodeIfPresent(Hidden.self, forKey: .favorites)
            ?? decoder.container(keyedBy: OldKeys.self).decodeIfPresent(Hidden.self, forKey: .favourites)
        layouts = try c.decodeIfPresent([LayoutPreset].self, forKey: .layouts)
        defaultLayout = try c.decodeIfPresent(String.self, forKey: .defaultLayout)
        app = try c.decodeIfPresent([String: JSONValue].self, forKey: .app)
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }
}

enum PresetKind: String {
    case sheet, artwork
}

/// Built-in presets: exactly spec/presets/builtin.json (checked by the tests).
enum BuiltinPresets {
    static let sheets: [SheetPreset] = [
        .init(name: "A6", w: 105, h: 148, group: .paper),
        .init(name: "A5", w: 148, h: 210, group: .paper),
        .init(name: "A4", w: 210, h: 297, group: .paper),
        .init(name: "A3", w: 297, h: 420, group: .paper),
        .init(name: "JIS B5", w: 182, h: 257, group: .paper),
        .init(name: "US Letter", w: 215.9, h: 279.4, group: .paper),
        .init(name: "US Legal", w: 215.9, h: 355.6, group: .paper),
        .init(name: "Half Letter", w: 139.7, h: 215.9, group: .paper),
        .init(name: "Executive", w: 184.15, h: 266.7, group: .paper),
        .init(name: "Tabloid 11×17″", w: 279.4, h: 431.8, group: .paper),
        .init(name: "3.5×5″", w: 88.9, h: 127, group: .photo),
        .init(name: "4×6″", w: 101.6, h: 152.4, group: .photo),
        .init(name: "5×7″", w: 127, h: 177.8, group: .photo),
        .init(name: "8×10″", w: 203.2, h: 254, group: .photo),
        .init(name: "10×15 cm", w: 100, h: 150, group: .photo),
        .init(name: "13×18 cm", w: 130, h: 180, group: .photo),
        .init(name: "Hagaki postcard", w: 100, h: 148, group: .photo),
        .init(name: "SRA3", w: 320, h: 450, group: .large),
        .init(name: "12×18″", w: 304.8, h: 457.2, group: .large),
        .init(name: "13×19″", w: 330.2, h: 482.6, group: .large),
    ]
    /// Standard holds the CLI's defaults (§10).
    static let layouts: [LayoutPreset] = [.init(name: "Standard", layout: LayoutSettings(LayoutCommand.defaultProject(art: [])))]
    static let artwork: [ArtworkPreset] = [
        .init(name: "Business card", w: 85, h: 55),
        .init(name: "Business card US", w: 88.9, h: 50.8),
        .init(name: "Card 90×50", w: 90, h: 50),
        .init(name: "Credit card", w: 85.6, h: 53.98),
        .init(name: "A7", w: 74, h: 105),
        .init(name: "A6", w: 105, h: 148),
        .init(name: "A5", w: 148, h: 210),
        .init(name: "Square 50", w: 50, h: 50),
        .init(name: "Square 70", w: 70, h: 70),
    ]
}

/// User presets plus built-ins. Lookup is case-insensitive; a user preset wins over a
/// built-in of the same name; hidden presets are left out of lists but still resolve.
struct Presets {
    var user: PresetsFile

    static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    static func checkName(_ name: String) throws {
        guard (1...80).contains(name.count) else { throw ProjectError(message: "a preset name must be 1 to 80 characters") }
        guard !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            throw ProjectError(message: "a preset name can't have control characters")
        }
    }

    /// A layout preset follows every rule of a project's fields (§11 item 1).
    static func check(layout l: LayoutPreset) throws {
        try checkName(l.name)
        let problems = l.layout.project.validationErrors()
        if !problems.isEmpty { throw ProjectError(message: "layout '\(l.name)': " + problems.joined(separator: "; ")) }
    }

    // MARK: Layouts (§11)

    static let standardName = "Standard"

    func layout(named name: String) -> LayoutPreset? {
        user.layouts?.first { Presets.same($0.name, name) } ?? BuiltinPresets.layouts.first { Presets.same($0.name, name) }
    }

    /// The layout new projects start from: the default, or Standard.
    var defaultLayout: LayoutPreset {
        user.defaultLayout.flatMap { layout(named: $0) } ?? BuiltinPresets.layouts[0]
    }

    /// Built-ins first (unless a user layout has the name), then the user's.
    func listLayouts() -> [(preset: LayoutPreset, custom: Bool, isDefault: Bool)] {
        let user = self.user.layouts ?? []
        let builtins = BuiltinPresets.layouts.filter { b in !user.contains { Presets.same($0.name, b.name) } }
        let d = defaultLayout.name
        return builtins.map { ($0, false, Presets.same($0.name, d)) } + user.map { ($0, true, Presets.same($0.name, d)) }
    }

    /// Saves (or replaces, in its place) a user layout.
    mutating func saveLayout(_ l: LayoutPreset) throws {
        try Presets.check(layout: l)
        var list = user.layouts ?? []
        if let i = list.firstIndex(where: { Presets.same($0.name, l.name) }) { list[i] = l } else {
            guard list.count < PresetsFile.maxLayouts else { throw ProjectError(message: "at most \(PresetsFile.maxLayouts) layouts") }
            list.append(l)
        }
        user.layouts = list
    }

    mutating func deleteLayout(_ name: String) throws {
        guard let i = user.layouts?.firstIndex(where: { Presets.same($0.name, name) }) else {
            let builtin = BuiltinPresets.layouts.contains { Presets.same($0.name, name) }
            throw ProjectError(message: builtin ? "'\(name)' is built in and can't be deleted" : "no layout named '\(name)'")
        }
        user.layouts?.remove(at: i)
        if let d = user.defaultLayout, Presets.same(d, name) { user.defaultLayout = nil }
    }

    /// Renames a user layout, keeping its place and whether it is the default.
    mutating func renameLayout(_ name: String, to new: String) throws {
        try Presets.checkName(new)
        guard let i = user.layouts?.firstIndex(where: { Presets.same($0.name, name) }) else { throw ProjectError(message: "no layout named '\(name)'") }
        if !Presets.same(name, new), user.layouts?.contains(where: { Presets.same($0.name, new) }) == true {
            throw ProjectError(message: "there is already a layout named '\(new)'")
        }
        user.layouts?[i].name = new
        if let d = user.defaultLayout, Presets.same(d, name) { user.defaultLayout = new }
    }

    mutating func setDefaultLayout(_ name: String) throws {
        guard let l = layout(named: name) else { throw ProjectError(message: "no layout named '\(name)'") }
        user.defaultLayout = l.name
    }

    /// §11 Apply: the five fields replaced, `manual` cleared; artwork and page groups kept.
    static func apply(_ l: LayoutSettings, to project: Project) -> Project {
        var p = project
        (p.sheet, p.spacing, p.grid, p.copies, p.marks) = (l.sheet, l.spacing, l.grid, l.copies, l.marks)
        p.manual = nil
        return p
    }

    /// §11 New project: the default layout applied to an empty project.
    func newProject() -> Project {
        Presets.apply(defaultLayout.layout, to: LayoutCommand.defaultProject(art: []))
    }

    /// This app's own preferences in the file (§11), if any.
    var macPreferences: [String: JSONValue] { user.app?["mac"]?.object ?? [:] }

    mutating func setMacPreferences(_ prefs: [String: JSONValue]) {
        var app = user.app ?? [:]
        app["mac"] = prefs.isEmpty ? nil : .object(prefs)
        user.app = app.isEmpty ? nil : app
    }

    static func checkSize(_ w: Double, _ h: Double) throws {
        guard (1...5000).contains(w), (1...5000).contains(h) else {
            throw ProjectError(message: "preset sizes must be 1 to 5000 mm on each side")
        }
    }

    func hiddenNames(_ kind: PresetKind) -> [String] {
        (kind == .sheet ? user.hidden?.sheets : user.hidden?.artwork) ?? []
    }

    func isHidden(_ kind: PresetKind, _ name: String) -> Bool {
        hiddenNames(kind).contains { Presets.same($0, name) }
    }

    func sheet(named name: String) -> SheetPreset? {
        user.sheets.first { Presets.same($0.name, name) } ?? BuiltinPresets.sheets.first { Presets.same($0.name, name) }
    }

    func artwork(named name: String) -> ArtworkPreset? {
        user.artwork.first { Presets.same($0.name, name) } ?? BuiltinPresets.artwork.first { Presets.same($0.name, name) }
    }

    func favoriteNames(_ kind: PresetKind) -> [String] {
        (kind == .sheet ? user.favorites?.sheets : user.favorites?.artwork) ?? []
    }

    func isFavorite(_ kind: PresetKind, _ name: String) -> Bool {
        favoriteNames(kind).contains { Presets.same($0, name) }
    }

    /// Favorites first, in the order they were marked, then the rest in list order.
    private func favoritesFirst<T>(_ kind: PresetKind, _ items: [(T, Bool)], _ name: (T) -> String) -> [(preset: T, custom: Bool, favorite: Bool)] {
        let favs = favoriteNames(kind)
        let rank = { (n: String) in favs.firstIndex { Presets.same($0, n) } }
        let first = items.compactMap { i in rank(name(i.0)).map { (i, $0) } }.sorted { $0.1 < $1.1 }.map { ($0.0.0, $0.0.1, true) }
        let rest = items.filter { rank(name($0.0)) == nil }.map { ($0.0, $0.1, false) }
        return first + rest
    }

    /// Visible presets: favorites first, then built-ins (unless a user preset has the name), then user presets.
    func listSheets() -> [(preset: SheetPreset, custom: Bool, favorite: Bool)] {
        let builtins = BuiltinPresets.sheets.filter { b in !user.sheets.contains { Presets.same($0.name, b.name) } }
        let all = (builtins.map { ($0, false) } + user.sheets.map { ($0, true) }).filter { !isHidden(.sheet, $0.0.name) }
        return favoritesFirst(.sheet, all, \.name)
    }

    func listArtwork() -> [(preset: ArtworkPreset, custom: Bool, favorite: Bool)] {
        let builtins = BuiltinPresets.artwork.filter { b in !user.artwork.contains { Presets.same($0.name, b.name) } }
        let all = (builtins.map { ($0, false) } + user.artwork.map { ($0, true) }).filter { !isHidden(.artwork, $0.0.name) }
        return favoritesFirst(.artwork, all, \.name)
    }

    mutating func setFavorite(_ kind: PresetKind, _ name: String, _ favorite: Bool) throws {
        let exists = kind == .sheet ? sheet(named: name) != nil : artwork(named: name) != nil
        guard exists || !favorite else { throw ProjectError(message: "no \(kind.rawValue) preset named '\(name)'") }
        var names = favoriteNames(kind)
        if favorite { if !names.contains(where: { Presets.same($0, name) }) { names.append(name) } } else { names.removeAll { Presets.same($0, name) } }
        var f = user.favorites ?? PresetsFile.Hidden()
        if kind == .sheet { f.sheets = names } else { f.artwork = names }
        user.favorites = f
    }

    mutating func add(sheet p: SheetPreset) throws {
        try Presets.checkName(p.name); try Presets.checkSize(p.w, p.h)
        user.sheets.removeAll { Presets.same($0.name, p.name) }
        user.sheets.append(p)
    }

    mutating func add(artwork p: ArtworkPreset) throws {
        try Presets.checkName(p.name); try Presets.checkSize(p.w, p.h)
        user.artwork.removeAll { Presets.same($0.name, p.name) }
        user.artwork.append(p)
    }

    mutating func delete(_ kind: PresetKind, _ name: String) throws {
        let before = kind == .sheet ? user.sheets.count : user.artwork.count
        if kind == .sheet { user.sheets.removeAll { Presets.same($0.name, name) } } else { user.artwork.removeAll { Presets.same($0.name, name) } }
        let after = kind == .sheet ? user.sheets.count : user.artwork.count
        if before != after, !(kind == .sheet ? BuiltinPresets.sheets : []).contains(where: { Presets.same($0.name, name) }),
           !(kind == .artwork ? BuiltinPresets.artwork : []).contains(where: { Presets.same($0.name, name) }) {
            try setFavorite(kind, name, false)
        }
        if before == after {
            let builtin = kind == .sheet ? BuiltinPresets.sheets.contains { Presets.same($0.name, name) } : BuiltinPresets.artwork.contains { Presets.same($0.name, name) }
            throw ProjectError(message: builtin ? "'\(name)' is built in; hide it instead" : "no \(kind.rawValue) preset named '\(name)'")
        }
    }

    mutating func setHidden(_ kind: PresetKind, _ name: String, _ hidden: Bool) throws {
        let exists = kind == .sheet ? sheet(named: name) != nil : artwork(named: name) != nil
        guard exists || !hidden else { throw ProjectError(message: "no \(kind.rawValue) preset named '\(name)'") }
        var names = hiddenNames(kind).filter { !Presets.same($0, name) }
        if hidden { names.append(name) }
        var h = user.hidden ?? PresetsFile.Hidden()
        if kind == .sheet { h.sheets = names } else { h.artwork = names }
        user.hidden = h
    }

    mutating func importFile(_ file: PresetsFile, replace: Bool) throws {
        if replace { user = file; return }
        for l in file.layouts ?? [] { try saveLayout(l) }
        if user.defaultLayout == nil, let d = file.defaultLayout, layout(named: d) != nil { user.defaultLayout = d }
        if let app = file.app {
            var mine = user.app ?? [:]
            for (k, v) in app { mine[k] = v }
            user.app = mine
        }
        for s in file.sheets { try add(sheet: s) }
        for a in file.artwork { try add(artwork: a) }
        for n in file.hidden?.sheets ?? [] where !isHidden(.sheet, n) { try setHidden(.sheet, n, true) }
        for n in file.hidden?.artwork ?? [] where !isHidden(.artwork, n) { try setHidden(.artwork, n, true) }
        for n in file.favorites?.sheets ?? [] where !isFavorite(.sheet, n) && sheet(named: n) != nil { try setFavorite(.sheet, n, true) }
        for n in file.favorites?.artwork ?? [] where !isFavorite(.artwork, n) && artwork(named: n) != nil { try setFavorite(.artwork, n, true) }
    }
}

/// Where the Mac keeps user presets: Application Support, or REPEATCROP_PRESETS (tests).
enum PresetsStore {
    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["REPEATCROP_PRESETS"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("RepeatAndCrop/presets.json")
    }

    static func load() throws -> Presets {
        guard FileManager.default.fileExists(atPath: url.path) else { return Presets(user: PresetsFile()) }
        // Check the size and type before reading (1 MB limit, regular files only).
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.type] as? FileAttributeType) == .typeRegular,
              ((attributes[.size] as? NSNumber)?.intValue ?? 0) <= 1_048_576 else {
            throw ProjectError(message: "the presets file is not a regular file under 1 MB")
        }
        return Presets(user: try PresetsFile.decode(Data(contentsOf: url)))
    }

    static func save(_ presets: Presets) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try presets.user.encoded().write(to: url, options: .atomic)
        NotificationCenter.default.post(name: Notification.Name("RepeatAndCropSettingsChanged"), object: nil)
    }
}
