// Resolving sizes (spec/SPEC.md §6). Pure Swift, no AppKit.

import Foundation

/// Tolerance for `a ≤ b` comparisons (spec §2).
let layoutEpsilon = 1e-6

/// Result of the `inspect` operation (spec §5). Page sizes in mm.
struct ArtworkInfo: Codable, Equatable {
    enum Kind: String, Codable { case raster, vector }
    var id: String
    var kind: Kind
    var pixelWidth: Double?
    var pixelHeight: Double?
    var pageWidth: Double?
    var pageHeight: Double?
}

/// The sizing fields shared by the grid and an override.
struct SizeSettings: Equatable {
    var sizing: Project.Sizing
    var w: Double
    var h: Double
    var perSheet: Int
    var bleed: Double
    var bleedModel: Project.BleedModel
    var rotate: Bool

    init(_ g: Project.Grid) {
        (sizing, w, h, perSheet, bleed, bleedModel, rotate) = (g.sizing, g.w, g.h, g.perSheet, g.bleed, g.bleedModel, g.rotate)
    }

    init(_ o: Project.Override) {
        (sizing, w, h, perSheet, bleed, bleedModel, rotate) = (o.sizing, o.w, o.h, o.perSheet, o.bleed, o.bleedModel, o.rotate)
    }
}

struct SheetGeometry: Equatable {
    /// Sheet size after orientation (spec §4).
    var width: Double
    var height: Double
    var margin: Double
    /// Printable area (spec §3).
    var printableWidth: Double { width - 2 * margin }
    var printableHeight: Double { height - 2 * margin }

    init(_ project: Project) {
        let (a, b) = (project.sheet.size.w, project.sheet.size.h)
        let portrait = project.sheet.orientation == .portrait
        width = portrait ? min(a, b) : max(a, b)
        height = portrait ? max(a, b) : min(a, b)
        margin = project.sheet.margin
    }
}

/// One artwork after §6: its boxes (unrotated), bleed and effective dpi.
struct ResolvedArtwork: Equatable {
    var artwork: Project.Artwork
    var settings: SizeSettings
    var boxWidth: Double
    var boxHeight: Double
    var trimWidth: Double
    var trimHeight: Double
    var bleed: Double
    /// Raster artwork only.
    var dpi: Double?
}

enum Resolver {
    /// Scale `s` for one artwork's settings (spec §6).
    static func scale(_ g: SizeSettings, printableWidth aw: Double, printableHeight ah: Double, gapX gx: Double, gapY gy: Double) -> Double {
        guard g.sizing != .fixed else { return 1 }
        let ex = g.bleedModel == .around ? 2 * g.bleed : 0
        let n = max(1, g.perSheet)
        var orientations = [(g.w, g.h)]
        if g.rotate { orientations.append((g.h, g.w)) }
        var best = -Double.infinity
        for (w0, h0) in orientations {
            for c in 1...n {
                let r = (n + c - 1) / c
                let cd = Double(c), rd = Double(r)
                let sc = min((aw - (cd - 1) * gx - cd * ex) / (cd * w0), (ah - (rd - 1) * gy - rd * ex) / (rd * h0))
                best = max(best, sc)
            }
        }
        var s = max(0, best)
        if g.sizing == .fitNMax { s = min(s, 1) }
        return s * 0.999999
    }

    /// The `resolve` operation for one artwork. `nil` when its trim would be 0 or negative (`bleed_exceeds_size`).
    static func resolve(_ artwork: Project.Artwork, in project: Project, info: ArtworkInfo?) -> ResolvedArtwork? {
        let sheet = SheetGeometry(project)
        let g = artwork.override.map(SizeSettings.init) ?? SizeSettings(project.grid)
        let s = scale(g, printableWidth: sheet.printableWidth, printableHeight: sheet.printableHeight,
                      gapX: project.spacing.gapX, gapY: project.spacing.gapY)
        let b = g.bleed
        let boxW, boxH, trimW, trimH: Double
        switch g.bleedModel {
        case .inside:
            (boxW, boxH) = (g.w * s, g.h * s)
            (trimW, trimH) = (boxW - 2 * b, boxH - 2 * b)
        case .around:
            (trimW, trimH) = (g.w * s, g.h * s)
            (boxW, boxH) = (trimW + 2 * b, trimH + 2 * b)
        }
        guard trimW > layoutEpsilon, trimH > layoutEpsilon else { return nil }

        var dpi: Double?
        if let info, info.kind == .raster, let pw = info.pixelWidth, let ph = info.pixelHeight, pw > 0, ph > 0 {
            let rx = pw / (boxW / 25.4), ry = ph / (boxH / 25.4)
            dpi = artwork.fit == .cover ? max(rx, ry) : min(rx, ry)
        }
        return ResolvedArtwork(artwork: artwork, settings: g, boxWidth: boxW, boxHeight: boxH,
                               trimWidth: trimW, trimHeight: trimH, bleed: b, dpi: dpi)
    }
}
