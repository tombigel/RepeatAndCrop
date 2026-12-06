// Item shape from the artwork: the first artwork added to an empty project sets the
// shared size's proportions, and the Size popover can match them again.

import Foundation

extension ArtworkInfo {
    /// This info as the artwork is drawn: width and height swapped by its own quarter
    /// turn (§4). For the app's shape helpers only; layout takes the info as inspected.
    func turned(for art: Project.Artwork) -> ArtworkInfo { turned(by: art.quarterTurn) }

    /// Width and height swapped for a quarter turn (90 or 270).
    func turned(by degrees: Int) -> ArtworkInfo {
        guard degrees % 180 == 90 else { return self }
        var t = self
        (t.pixelWidth, t.pixelHeight) = (pixelHeight, pixelWidth)
        (t.pageWidth, t.pageHeight) = (pageHeight, pageWidth)
        return t
    }
}

enum ArtworkShape {
    /// Width : height of the artwork as drawn (upright), or nil.
    static func aspect(_ info: ArtworkInfo?) -> Double? {
        guard let info else { return nil }
        let (w, h): (Double?, Double?) = info.kind == .raster ? (info.pixelWidth, info.pixelHeight) : (info.pageWidth, info.pageHeight)
        guard let w, let h, w > 0, h > 0 else { return nil }
        return w / h
    }

    /// False when the artwork's box has the artwork's own shape: then Cover and
    /// Contain draw it the same, and the Fit switch seems to do nothing.
    static let sameShapeNote = "The artwork and the size have the same shape, so Cover and Contain are the same here. You won't see a difference."

    static func fitMatters(_ art: Project.Artwork, in project: Project, info: ArtworkInfo?) -> Bool {
        // Drawn with its effective turn (§6): its own, or turned to match its box.
        guard let info, let box = Resolver.resolve(art, in: project, info: info), let r = aspect(info.turned(by: box.turn)),
              box.boxWidth > 0, box.boxHeight > 0 else { return true }
        return abs(log((box.boxWidth / box.boxHeight) / r)) > 0.005
    }

    /// A size for the artwork. Vector artwork with a real size uses it, shrunk to fit
    /// the printable area; otherwise the current longer side is kept and the other
    /// follows the artwork's proportions. Rounded to 0.1 mm.
    static func size(for info: ArtworkInfo, keepingLongSide long: Double, printable: (w: Double, h: Double)) -> (w: Double, h: Double)? {
        guard let r = aspect(info) else { return nil }
        var w: Double, h: Double
        if info.kind == .vector, let pw = info.pageWidth, let ph = info.pageHeight {
            (w, h) = (pw, ph)
            // Fits as is, or turned; otherwise shrink until it fits one way.
            let fits = (w <= printable.w && h <= printable.h) || (h <= printable.w && w <= printable.h)
            if !fits {
                let s = max(min(printable.w / w, printable.h / h), min(printable.w / h, printable.h / w))
                (w, h) = (w * s, h * s)
            }
        } else if r >= 1 {
            (w, h) = (long, long / r)
        } else {
            (w, h) = (long * r, long)
        }
        let round = { (v: Double) in max(1, (v * 10).rounded() / 10) }
        return (round(w), round(h))
    }
}

extension Project {
    /// The shared size takes the artwork's shape (see `ArtworkShape.size`).
    mutating func adoptShape(of info: ArtworkInfo) {
        let sheet = SheetGeometry(self)
        guard let s = ArtworkShape.size(for: info, keepingLongSide: max(grid.w, grid.h),
                                        printable: (sheet.printableWidth, sheet.printableHeight)) else { return }
        (grid.w, grid.h) = s
        grid.preset = nil
    }
}

// MARK: - Page groups (§7.6)

enum PagesChoice: String, CaseIterable, Identifiable {
    case one, sizes, perArtwork
    var id: String { rawValue }
    var title: String {
        switch self {
        case .one: return "One layout"
        case .sizes: return "Another size on more pages"
        case .perArtwork: return "Each artwork on its own pages"
        }
    }
}

extension Project {
    var pagesChoice: PagesChoice {
        groups.isEmpty ? .one : (pageGroupsByArtwork == true ? .perArtwork : .sizes)
    }

    /// Settings of the group for new pages: the project's own grid and copies.
    private var baseGroup: PageGroup { PageGroup(name: nil, grid: grid, copies: copies, artwork: nil) }

    /// One layout: back to the shared grid (taking the first group's settings).
    mutating func useOneLayout() {
        if let first = groups.first { grid = first.grid; copies = first.copies }
        pageGroups = nil
        pageGroupsByArtwork = nil
    }

    /// Adds a group like `from` (or the last one) with every artwork; returns its index.
    @discardableResult
    mutating func addSizeGroup(copying from: Int? = nil) -> Int {
        var list = groups
        if list.isEmpty || pageGroupsByArtwork == true { list = [baseGroup] }
        var g = list[min(from ?? list.count - 1, list.count - 1)]
        g.artwork = nil
        g.name = nil
        list.append(g)
        pageGroups = list
        pageGroupsByArtwork = nil
        manual = nil
        return list.count - 1
    }

    /// One group per artwork, each sized to its artwork's shape.
    mutating func usePagesPerArtwork(infos: [String: ArtworkInfo]) {
        pageGroupsByArtwork = true
        pageGroups = []
        manual = nil
        syncPerArtworkGroups(infos: infos)
    }

    /// Keeps one group per artwork: groups of removed artwork go, new artwork gets a group.
    mutating func syncPerArtworkGroups(infos: [String: ArtworkInfo]) {
        guard pageGroupsByArtwork == true else { return }
        let old = Dictionary(groups.compactMap { g in g.artwork?.first.map { ($0, g) } }, uniquingKeysWith: { a, _ in a })
        let template = groups.first ?? baseGroup
        pageGroups = artwork.map { art in
            if var g = old[art.id] { g.name = art.name; return g }
            var p = self
            p.grid = template.grid
            if let info = infos[art.id] { p.adoptShape(of: info.turned(for: art)) }
            var copies = template.copies
            if copies.mode == .auto { copies.mode = .fill }
            return PageGroup(name: art.name, grid: p.grid, copies: copies, artwork: [art.id])
        }
    }

    /// Removes group `index`; with one left, back to one layout.
    mutating func removeGroup(_ index: Int) {
        guard groups.indices.contains(index) else { return }
        var list = groups
        list.remove(at: index)
        if list.count <= 1 && pageGroupsByArtwork != true {
            pageGroups = list
            useOneLayout()
        } else {
            pageGroups = list
        }
    }

    /// The project as the bottom bar sees it while group `index` is shown: that group's
    /// grid and copies in place of the shared ones.
    func editing(group index: Int?) -> Project {
        guard let i = index, groups.indices.contains(i) else { return self }
        var p = self
        p.grid = groups[i].grid
        p.copies = groups[i].copies
        return p
    }

    /// Writes an edited copy back: grid and copies into the group, the rest as is.
    mutating func apply(_ edited: Project, group index: Int?) {
        guard let i = index, groups.indices.contains(i) else { self = edited; return }
        var p = edited
        p.grid = grid
        p.copies = copies
        var list = groups
        list[i].grid = edited.grid
        list[i].copies = edited.copies
        p.pageGroups = list
        self = p
    }

    /// "Stickers" or "50 × 50 mm" for a group.
    func groupLabel(_ index: Int, units: Units) -> String {
        guard groups.indices.contains(index) else { return "" }
        let g = groups[index]
        return g.name ?? units.format(g.grid.w, g.grid.h)
    }
}

// MARK: - Switches shared by the Layout menu and the popovers

extension Project {
    var isLandscape: Bool {
        get { sheet.orientation == .landscape }
        set { sheet.orientation = newValue ? .landscape : .portrait }
    }
    /// Fit for every artwork at once (each can differ in the inspector; this reads the first).
    var fitAll: Fit {
        get { artwork.first?.fit ?? .cover }
        set { for i in artwork.indices { artwork[i].fit = newValue } }
    }
    var bleedInside: Bool {
        get { grid.bleedModel == .inside }
        set { grid.bleedModel = newValue ? .inside : .around }
    }
    var keepBleedProportions: Bool {
        get { grid.bleedProportional ?? false }
        set { grid.bleedProportional = newValue ? true : nil }
    }
    /// Match artwork orientation (§6 *Effective turn*): on unless `autoTurn` is false, which is
    /// the only value written.
    var matchArtworkOrientation: Bool {
        get { grid.autoTurn != false }
        set { grid.autoTurn = newValue ? nil : false }
    }
    var hasBackground: Bool {
        get { sheet.background != nil }
        set { sheet.background = newValue ? (sheet.background ?? "#FFFFFF") : nil }
    }
    var automaticMarkColour: Bool {
        get { marks.color == "auto" }
        set { marks.color = newValue ? "auto" : "#000000" }
    }
    var marksPreset: MarksPreset {
        get { MarksPreset.of(marks) }
        set { newValue.apply(to: &marks) }
    }
}
