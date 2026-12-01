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
    /// Favourite preset names, in the order they were marked (§11).
    var favourites: Hidden?

    static let maxBytes = 1024 * 1024

    static func decode(_ data: Data) throws -> PresetsFile {
        guard data.count <= maxBytes else { throw ProjectError(message: "presets file is larger than 1 MB") }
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
        return file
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

    func favouriteNames(_ kind: PresetKind) -> [String] {
        (kind == .sheet ? user.favourites?.sheets : user.favourites?.artwork) ?? []
    }

    func isFavourite(_ kind: PresetKind, _ name: String) -> Bool {
        favouriteNames(kind).contains { Presets.same($0, name) }
    }

    /// Favourites first, in the order they were marked, then the rest in list order.
    private func favouritesFirst<T>(_ kind: PresetKind, _ items: [(T, Bool)], _ name: (T) -> String) -> [(preset: T, custom: Bool, favourite: Bool)] {
        let favs = favouriteNames(kind)
        let rank = { (n: String) in favs.firstIndex { Presets.same($0, n) } }
        let first = items.compactMap { i in rank(name(i.0)).map { (i, $0) } }.sorted { $0.1 < $1.1 }.map { ($0.0.0, $0.0.1, true) }
        let rest = items.filter { rank(name($0.0)) == nil }.map { ($0.0, $0.1, false) }
        return first + rest
    }

    /// Visible presets: favourites first, then built-ins (unless a user preset has the name), then user presets.
    func listSheets() -> [(preset: SheetPreset, custom: Bool, favourite: Bool)] {
        let builtins = BuiltinPresets.sheets.filter { b in !user.sheets.contains { Presets.same($0.name, b.name) } }
        let all = (builtins.map { ($0, false) } + user.sheets.map { ($0, true) }).filter { !isHidden(.sheet, $0.0.name) }
        return favouritesFirst(.sheet, all, \.name)
    }

    func listArtwork() -> [(preset: ArtworkPreset, custom: Bool, favourite: Bool)] {
        let builtins = BuiltinPresets.artwork.filter { b in !user.artwork.contains { Presets.same($0.name, b.name) } }
        let all = (builtins.map { ($0, false) } + user.artwork.map { ($0, true) }).filter { !isHidden(.artwork, $0.0.name) }
        return favouritesFirst(.artwork, all, \.name)
    }

    mutating func setFavourite(_ kind: PresetKind, _ name: String, _ favourite: Bool) throws {
        let exists = kind == .sheet ? sheet(named: name) != nil : artwork(named: name) != nil
        guard exists || !favourite else { throw ProjectError(message: "no \(kind.rawValue) preset named '\(name)'") }
        var names = favouriteNames(kind)
        if favourite { if !names.contains(where: { Presets.same($0, name) }) { names.append(name) } } else { names.removeAll { Presets.same($0, name) } }
        var f = user.favourites ?? PresetsFile.Hidden()
        if kind == .sheet { f.sheets = names } else { f.artwork = names }
        user.favourites = f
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
            try setFavourite(kind, name, false)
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
        for s in file.sheets { try add(sheet: s) }
        for a in file.artwork { try add(artwork: a) }
        for n in file.hidden?.sheets ?? [] where !isHidden(.sheet, n) { try setHidden(.sheet, n, true) }
        for n in file.hidden?.artwork ?? [] where !isHidden(.artwork, n) { try setHidden(.artwork, n, true) }
        for n in file.favourites?.sheets ?? [] where !isFavourite(.sheet, n) && sheet(named: n) != nil { try setFavourite(.sheet, n, true) }
        for n in file.favourites?.artwork ?? [] where !isFavourite(.artwork, n) && artwork(named: n) != nil { try setFavourite(.artwork, n, true) }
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
    }
}
