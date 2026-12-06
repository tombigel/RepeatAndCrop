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
    /// SVG only: the lowest dpi of its embedded images at its natural size (spec §9 step 8).
    var imageDpi: Double?
    /// SVG only: `svg_text` and `svg_content_removed` (spec §9 step 8).
    var warnings: [Layout.WarningCode]?

    init(id: String, kind: Kind, pixelWidth: Double? = nil, pixelHeight: Double? = nil, pageWidth: Double? = nil,
         pageHeight: Double? = nil, imageDpi: Double? = nil, warnings: [Layout.WarningCode]? = nil) {
        (self.id, self.kind, self.pixelWidth, self.pixelHeight, self.pageWidth, self.pageHeight, self.imageDpi, self.warnings)
            = (id, kind, pixelWidth, pixelHeight, pageWidth, pageHeight, imageDpi, warnings)
    }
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
    var proportional = false
    /// §6 *Effective turn* step 2 is allowed (`autoTurn` absent or true).
    var autoTurn = true

    init(_ g: Project.Grid) {
        (sizing, w, h, perSheet, bleed, bleedModel, rotate) = (g.sizing, g.w, g.h, g.perSheet, g.bleed, g.bleedModel, g.rotate)
        proportional = g.bleedProportional ?? false
        autoTurn = g.autoTurn != false
    }

    init(_ o: Project.Override) {
        (sizing, w, h, perSheet, bleed, bleedModel, rotate) = (o.sizing, o.w, o.h, o.perSheet, o.bleed, o.bleedModel, o.rotate)
        proportional = o.bleedProportional ?? false
        autoTurn = o.autoTurn != false
    }

    /// §6 bleed per axis, unrotated: `bx` left and right, `by` top and bottom.
    var bleeds: (bx: Double, by: Double) {
        guard proportional, w + h > 0 else { return (bleed, bleed) }
        return SizeSettings.proportionalBleed(bleed, w: w, h: h)
    }

    /// `clamp(2b·w/(w+h))`, `clamp(2b·h/(w+h))` with clamp to [b/2, 3b/2].
    static func proportionalBleed(_ b: Double, w: Double, h: Double) -> (bx: Double, by: Double) {
        guard w + h > 0 else { return (b, b) }
        let clamp = { (v: Double) in min(max(v, b / 2), 3 * b / 2) }
        return (clamp(2 * b * w / (w + h)), clamp(2 * b * h / (w + h)))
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
    /// Unrotated bleed on the left and right (`bx`) and top and bottom (`by`).
    var bleedX: Double
    var bleedY: Double
    /// The larger of the two, for "has bleed" checks.
    var bleed: Double { max(bleedX, bleedY) }
    /// Raster artwork, and vector artwork with `imageDpi`.
    var dpi: Double?
    /// §6 *Effective turn*: 0, 90, 180 or 270, clockwise.
    var turn = 0
    /// The turn came from step 2 (the artwork's shape doesn't match its box).
    var autoTurned = false
}

enum Resolver {
    /// Scale `s` for one artwork's settings (spec §6).
    static func scale(_ g: SizeSettings, printableWidth aw: Double, printableHeight ah: Double, gapX gx: Double, gapY gy: Double) -> Double {
        guard g.sizing != .fixed else { return 1 }
        let (bx, by) = g.bleeds
        let (exw, exh) = g.bleedModel == .around ? (2 * bx, 2 * by) : (0, 0)
        let n = min(max(1, g.perSheet), 5000) // §13 limit, clamped even if not validated
        var orientations = [(g.w, g.h, exw, exh)]
        if g.rotate { orientations.append((g.h, g.w, exh, exw)) }
        var best = -Double.infinity
        for (w0, h0, ew, eh) in orientations {
            for c in 1...n {
                let r = (n + c - 1) / c
                let cd = Double(c), rd = Double(r)
                let sc = min((aw - (cd - 1) * gx - cd * ew) / (cd * w0), (ah - (rd - 1) * gy - rd * eh) / (rd * h0))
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
        let (bx, by) = g.bleeds
        let boxW, boxH, trimW, trimH: Double
        switch g.bleedModel {
        case .inside:
            (boxW, boxH) = (g.w * s, g.h * s)
            (trimW, trimH) = (boxW - 2 * bx, boxH - 2 * by)
        case .around:
            (trimW, trimH) = (g.w * s, g.h * s)
            (boxW, boxH) = (trimW + 2 * bx, trimH + 2 * by)
        }
        guard trimW > layoutEpsilon, trimH > layoutEpsilon else { return nil }

        let (turn, autoTurned) = effectiveTurn(artwork, info: info, settings: g, boxWidth: boxW, boxHeight: boxH)

        // Effective dpi: cover scales the image until it covers the box, so the smaller
        // ratio decides; contain until it fits, so the larger one does.
        var dpi: Double?
        // The pixel or natural size is turned by the effective turn first.
        let sideways = turn % 180 == 90
        if let info, info.kind == .raster, var pw = info.pixelWidth, var ph = info.pixelHeight, pw > 0, ph > 0 {
            if sideways { swap(&pw, &ph) }
            let rx = pw / (boxW / 25.4), ry = ph / (boxH / 25.4)
            dpi = artwork.fit == .cover ? min(rx, ry) : max(rx, ry)
        } else if let info, info.kind == .vector, let d = info.imageDpi, d > 0,
                  var iw = info.pageWidth, var ih = info.pageHeight, iw > 0, ih > 0 {
            if sideways { swap(&iw, &ih) }
            let kx = boxW / iw, ky = boxH / ih
            let k = artwork.fit == .cover ? max(kx, ky) : min(kx, ky)
            if k > 0 { dpi = d / k }
        }
        return ResolvedArtwork(artwork: artwork, settings: g, boxWidth: boxW, boxHeight: boxH,
                               trimWidth: trimW, trimHeight: trimH, bleedX: bx, bleedY: by, dpi: dpi,
                               turn: turn, autoTurned: autoTurned)
    }

    /// §6 *Effective turn*: the artwork's own turn; else a quarter turn when `autoTurn` is on
    /// and the artwork (before any turn) and its unrotated box are one landscape, one portrait.
    static func effectiveTurn(_ artwork: Project.Artwork, info: ArtworkInfo?, settings g: SizeSettings,
                              boxWidth bw: Double, boxHeight bh: Double) -> (turn: Int, autoTurned: Bool) {
        if artwork.quarterTurn != 0 { return (artwork.quarterTurn, false) }
        guard g.autoTurn, let info else { return (0, false) }
        let (w, h) = info.kind == .raster ? (info.pixelWidth, info.pixelHeight) : (info.pageWidth, info.pageHeight)
        guard let w, let h, w > 0, h > 0 else { return (0, false) }
        let art = w > h * 1.001 ? 1 : h > w * 1.001 ? -1 : 0
        let box = bw - bh > 0.001 ? 1 : bh - bw > 0.001 ? -1 : 0
        return art * box < 0 ? (90, true) : (0, false)
    }
}
