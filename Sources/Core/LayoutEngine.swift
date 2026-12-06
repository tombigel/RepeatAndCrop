// The layout operation (spec/SPEC.md §7). Pure Swift, no AppKit.

import Foundation

/// Rounds to 0.001 mm for output (spec §2).
func roundMM(_ v: Double) -> Double {
    let r = (v * 1000).rounded() / 1000
    return r == 0 ? 0 : r
}

enum LayoutEngine {
    /// Total items a layout may hold (spec §7.3).
    static let maxItems = 5000
    /// Below this effective dpi a artwork gets `low_dpi` (spec §5).
    static let lowDPI = 200.0

    private struct Oriented {
        var resolved: ResolvedArtwork
        /// Oriented artwork box.
        var w: Double
        var h: Double
        /// Placed bleed: left and right, top and bottom (swapped when rotated, §6).
        var bl: Double
        var bt: Double
        var rotation: Int

        init(_ r: ResolvedArtwork, rotated: Bool) {
            resolved = r
            (w, h) = rotated ? (r.boxHeight, r.boxWidth) : (r.boxWidth, r.boxHeight)
            (bl, bt) = rotated ? (r.bleedY, r.bleedX) : (r.bleedX, r.bleedY)
            rotation = rotated ? 90 : 0
        }
    }

    private struct Placed {
        var sheet: Int
        /// Artwork box top-left relative to the printable area (auto) or the sheet (manual).
        var x: Double
        var y: Double
        var item: Oriented
    }

    /// The `layout` operation. Never fails on a project that passed validation.
    static func layout(_ project: Project, infos: [ArtworkInfo]) -> Layout {
        project.groups.isEmpty || project.manual != nil ? layoutOne(project, infos: infos) : layoutGroups(project, infos: infos)
    }

    /// The project as page group `index` lays it out (§7.6): the group's grid, copies and
    /// artwork, no overrides, no own copies, no groups.
    static func project(_ project: Project, forGroup index: Int) -> Project {
        var p = project
        let g = project.groups[index]
        p.grid = g.grid
        p.copies = g.copies
        p.pageGroups = nil
        let wanted = g.artwork.map(Set.init)
        p.artwork = project.artwork.filter { wanted?.contains($0.id) ?? true }.map {
            var a = $0; a.override = nil; a.copies = nil; return a
        }
        return p
    }

    /// §7.6: one layout per group, sheets one after another.
    private static func layoutGroups(_ project: Project, infos: [ArtworkInfo]) -> Layout {
        var sheets: [Layout.Sheet] = []
        var warnings: [Layout.Warning] = []
        var total = 0
        for i in project.groups.indices where total < maxItems {
            let part = layoutOne(Self.project(project, forGroup: i), infos: infos)
            for w in part.warnings where !warnings.contains(w) { warnings.append(w) }
            for var sheet in part.sheets where !sheet.items.isEmpty && total < maxItems {
                sheet.items = Array(sheet.items.prefix(maxItems - total))
                total += sheet.items.count
                sheet.group = i
                sheets.append(sheet)
            }
        }
        if sheets.isEmpty { sheets = [Layout.Sheet(group: 0, items: [])] }
        return Layout(sheets: sheets, warnings: warnings)
    }

    private static func layoutOne(_ project: Project, infos: [ArtworkInfo]) -> Layout {
        var warnings: [Layout.Warning] = []
        let sheet = SheetGeometry(project)
        let aw = sheet.printableWidth, ah = sheet.printableHeight
        let gx = project.spacing.gapX, gy = project.spacing.gapY
        let infoByID = Dictionary(infos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // §6 sizes and §7.1 orientation.
        var oriented: [String: Oriented] = [:]
        func count(_ w: Double, _ h: Double) -> Double {
            ((aw + gx) / (w + gx) + layoutEpsilon).rounded(.down) * ((ah + gy) / (h + gy) + layoutEpsilon).rounded(.down)
        }
        /// 1 landscape, −1 portrait, 0 square (within 0.001 mm).
        func shape(_ w: Double, _ h: Double) -> Int { w - h > 0.001 ? 1 : h - w > 0.001 ? -1 : 0 }
        for art in project.artwork {
            guard let info = infoByID[art.id] else {
                warnings.append(.init(code: .loadFailed, artwork: art.id)); continue
            }
            guard let r = Resolver.resolve(art, in: project, info: info) else {
                warnings.append(.init(code: .bleedExceedsSize, artwork: art.id)); continue
            }
            // §7.1: turn when more fit; on a tie, when the box's shape doesn't match the area's.
            let turnedCount = count(r.boxHeight, r.boxWidth), straightCount = count(r.boxWidth, r.boxHeight)
            let rotated = r.settings.rotate && (turnedCount > straightCount
                || (turnedCount == straightCount && shape(r.boxWidth, r.boxHeight) * shape(aw, ah) < 0))
            let o = Oriented(r, rotated: rotated)
            if o.w > aw + layoutEpsilon || o.h > ah + layoutEpsilon {
                warnings.append(.init(code: .largerThanPrintable, artwork: art.id)); continue
            }
            if let dpi = r.dpi, dpi < lowDPI { warnings.append(.init(code: .lowDPI, artwork: art.id)) }
            for code in info.warnings ?? [] where code == .svgText || code == .svgContentRemoved {
                let w = Layout.Warning(code: code, artwork: art.id)
                if !warnings.contains(w) { warnings.append(w) }
            }
            oriented[art.id] = o
        }

        let placed: [Placed]
        let sheetCount: Int
        let offset: Double
        if let manual = project.manual {
            placed = manualItems(manual, oriented)
            sheetCount = min(max(1, manual.sheets), maxItems) // validated ≤ 5,000; clamped here too
            offset = 0
        } else {
            placed = autoPlace(project, oriented, aw: aw, ah: ah, gx: gx, gy: gy)
            sheetCount = max(1, (placed.map { $0.sheet }.max() ?? 0) + 1)
            offset = sheet.margin
        }

        // §7.4 centering, margin offset, trim positions.
        var sheets: [Layout.Sheet] = []
        // The sheet before: its box sizes, block and shift, so a sheet with the same grid
        // that holds fewer items keeps that grid's place (§7.4).
        var previous: (sizes: Set<String>, minX: Double, minY: Double, maxX: Double, maxY: Double, dx: Double, dy: Double)?
        for s in 0..<sheetCount {
            let onSheet = placed.filter { $0.sheet == s }
            var dx = 0.0, dy = 0.0
            if project.manual == nil, project.spacing.center, !onSheet.isEmpty {
                let minX = onSheet.map { $0.x }.min()!, minY = onSheet.map { $0.y }.min()!
                let maxX = onSheet.map { $0.x + $0.item.w }.max()!, maxY = onSheet.map { $0.y + $0.item.h }.max()!
                let sizes = Set(onSheet.map { "\(roundMM($0.item.w))x\(roundMM($0.item.h))" })
                if let p = previous, sizes.isSubset(of: p.sizes),
                   minX >= p.minX - layoutEpsilon, minY >= p.minY - layoutEpsilon,
                   maxX <= p.maxX + layoutEpsilon, maxY <= p.maxY + layoutEpsilon {
                    (dx, dy) = (p.dx, p.dy)
                } else {
                    dx = (aw - (maxX - minX)) / 2 - minX
                    dy = (ah - (maxY - minY)) / 2 - minY
                }
                previous = (sizes, minX, minY, maxX, maxY, dx, dy)
            }
            let items = onSheet.map { p -> Layout.Item in
                let (bl, bt) = (p.item.bl, p.item.bt)
                return Layout.Item(artwork: p.item.resolved.artwork.id,
                                   x: roundMM(p.x + dx + offset + bl), y: roundMM(p.y + dy + offset + bt),
                                   w: roundMM(p.item.w - 2 * bl), h: roundMM(p.item.h - 2 * bt),
                                   bleed: roundMM(bl), bleedY: abs(bl - bt) > 0.0005 ? roundMM(bt) : nil,
                                   rotation: p.item.rotation, autoTurned: p.item.resolved.autoTurned ? true : nil)
            }
            sheets.append(Layout.Sheet(items: items))
        }
        return Layout(sheets: sheets, warnings: warnings)
    }

    /// §7.2 placement with the §7.3 copies passes.
    private static func autoPlace(_ project: Project, _ oriented: [String: Oriented],
                                  aw: Double, ah: Double, gx: Double, gy: Double) -> [Placed] {
        var placed: [Placed] = []
        var s = 0, x = 0.0, y = 0.0, rowHeight = 0.0
        var itemsOnSheet = [0]

        func newSheet() {
            s += 1; x = 0; y = 0; rowHeight = 0
            itemsOnSheet.append(0)
        }
        /// Returns false with the state untouched (§7.2).
        func place(_ o: Oriented, mayAddSheet: Bool) -> Bool {
            guard placed.count < maxItems else { return false }
            let g = o.resolved.settings
            let cap = g.sizing == .fixed ? Int.max : g.perSheet
            var addSheet = false
            var (nx, ny, nRow) = (x, y, rowHeight)
            if itemsOnSheet[s] >= cap {
                if !mayAddSheet { return false }
                addSheet = true; (nx, ny, nRow) = (0, 0, 0)
            }
            if nx > 0 && nx + o.w > aw + layoutEpsilon {
                (nx, ny, nRow) = (0, ny + nRow + gy, 0)
            }
            if ny + o.h > ah + layoutEpsilon {
                if !mayAddSheet { return false }
                addSheet = true; (nx, ny, nRow) = (0, 0, 0)
            }
            if addSheet { newSheet() }
            placed.append(Placed(sheet: s, x: nx, y: ny, item: o))
            (x, y, rowHeight) = (nx + o.w + gx, ny, max(nRow, o.h))
            itemsOnSheet[s] += 1
            return true
        }

        let shared = project.artwork.filter { $0.override == nil }
        let overrides = project.artwork.filter { $0.override != nil }
        let fill: Bool
        switch project.copies.mode {
        case .auto: fill = shared.filter { $0.copies == nil }.count <= 1
        case .fill: fill = true
        case .exact: fill = false
        }
        let sharedCopies = project.copies.mode == .exact ? max(0, project.copies.n) : 1

        // First pass.
        for art in shared {
            guard let o = oriented[art.id] else { continue }
            let k = art.copies.map { max(0, $0) } ?? sharedCopies
            for _ in 0..<min(k, maxItems) { if placed.count >= maxItems { break }; _ = place(o, mayAddSheet: true) }
        }
        for art in overrides {
            guard let o = oriented[art.id], let g = art.override else { continue }
            let fitMode = g.sizing != .fixed
            if fitMode && itemsOnSheet[s] > 0 { newSheet() }
            let k = fitMode ? g.perSheet : max(1, g.qty)
            for _ in 0..<min(max(0, k), maxItems) { if placed.count >= maxItems { break }; _ = place(o, mayAddSheet: true) }
        }

        // Fill pass.
        var fillers: [Oriented] = []
        if fill { fillers += shared.filter { $0.copies == nil }.compactMap { oriented[$0.id] } }
        fillers += overrides.filter { $0.override?.sizing == .fixed && $0.override?.qty == 0 }.compactMap { oriented[$0.id] }
        // Round robin; a filler that no longer fits leaves the cycle.
        var i = 0
        while !fillers.isEmpty {
            i %= fillers.count
            if place(fillers[i], mayAddSheet: false) { i += 1 } else { fillers.remove(at: i) }
        }
        return placed
    }

    /// `manual` (spec §4): the given items unchanged; x, y are trim top-left on the sheet.
    private static func manualItems(_ manual: Project.Manual, _ oriented: [String: Oriented]) -> [Placed] {
        manual.items.prefix(maxItems).compactMap { item in
            guard let base = oriented[item.artwork] else { return nil }
            let o = Oriented(base.resolved, rotated: item.rotation == 90)
            return Placed(sheet: item.sheet, x: item.x - o.bl, y: item.y - o.bt, item: o)
        }
    }
}
