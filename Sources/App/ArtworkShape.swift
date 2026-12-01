// Item shape from the artwork: the first artwork added to an empty project sets the
// shared size's proportions, and the Size popover can match them again.

import Foundation

enum ArtworkShape {
    /// Width : height of the artwork as drawn (upright), or nil.
    static func aspect(_ info: ArtworkInfo?) -> Double? {
        guard let info else { return nil }
        let (w, h): (Double?, Double?) = info.kind == .raster ? (info.pixelWidth, info.pixelHeight) : (info.pageWidth, info.pageHeight)
        guard let w, let h, w > 0, h > 0 else { return nil }
        return w / h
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
