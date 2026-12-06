// The render operation (spec/SPEC.md §9) with Core Graphics. JPEG bytes go into the
// PDF as is (DCT passthrough), PNG losslessly, HEIF decoded and stored losslessly (Flate), PDF artwork as vector pages, SVG as
// vector paths (AppKit's SVG image drawn into the PDF context). Nothing is resampled.

import AppKit
import CoreGraphics
import Foundation
import ImageIO

enum PDFRenderer {
    /// One artwork ready to draw.
    private enum Drawable {
        /// A raster image as stored, its EXIF orientation, and its upright size in pixels.
        case raster(CGImage, orientation: Int, upright: CGSize)
        /// A PDF page, its CropBox (MediaBox when none) and its /Rotate in degrees.
        case page(CGPDFPage, box: CGRect, rotation: Int)
        /// A prepared SVG (§9 step 5) and its natural size in mm.
        case svg(NSImage, natural: CGSize)

        /// Natural size used for fitting (§9): pixels, or points after /Rotate.
        var natural: CGSize {
            switch self {
            case .raster(_, _, let upright): return upright
            case .page(_, let box, let r): return r % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
            case .svg(_, let natural): return natural
            }
        }
    }

    struct Result {
        var pdf: Data
        /// Artworks whose source could not be read at render time (`load_failed`).
        var failed: [String]
        /// Per sheet, the color of each mark segment for `auto` (nil otherwise). Set
        /// only when the marks are left out, so the caller can draw them itself.
        var markColors: [[CGColor]?] = []
    }

    static let pointsPerMM = 72 / 25.4

    private static func drawable(data: Data, page: Int) -> Drawable? {
        guard data.count <= ArtworkLimits.maxFileBytes else { return nil }
        switch Inspector.kind(of: data) {
        case .svg:
            // The prepared document has its root sized in px with a viewBox, so the
            // image's own size has the natural size's ratio and drawing it into a rect
            // maps the content exactly as §9 step 5 says.
            guard let doc = SVG.parse(data), let image = NSImage(data: doc.prepared),
                  image.size.width > 0, image.size.height > 0 else { return nil }
            return .svg(image, natural: CGSize(width: doc.width, height: doc.height))
        case .pdf:
            guard let p = Inspector.pdfPage(data: data, page: page) else { return nil }
            var box = p.getBoxRect(.cropBox)
            if box.isEmpty { box = p.getBoxRect(.mediaBox) }
            let rotation = ((Int(p.rotationAngle) % 360) + 360) % 360
            return box.isEmpty ? nil : .page(p, box: box, rotation: rotation)
        case .image:
            guard let provider = CGDataProvider(data: data as CFData), let format = Inspector.imageFormat(of: data) else { return nil }
            let image: CGImage?
            switch format {
            // These initializers keep the original encoding, so a PDF context writes JPEG
            // bytes unchanged and PNG losslessly.
            case .jpeg: image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            case .png: image = CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            case .heif:
                // PDF has no HEIF filter: the primary image is decoded (within the pixel
                // limits, checked from the header first) and the PDF context stores the
                // decoded pixels with Flate, losslessly, keeping the color profile (§9).
                guard let (w, h) = Inspector.pixelSize(of: data), w <= Double(ArtworkLimits.maxPixels), h <= Double(ArtworkLimits.maxPixels),
                      w * h <= ArtworkLimits.maxArea,
                      let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                image = CGImageSourceCreateImageAtIndex(source, Inspector.imageIndex(source), [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            }
            guard let image, image.width <= ArtworkLimits.maxPixels, image.height <= ArtworkLimits.maxPixels,
                  Double(image.width) * Double(image.height) <= ArtworkLimits.maxArea else { return nil }
            var orientation = 1
            if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
               let props = CGImageSourceCopyPropertiesAtIndex(source, Inspector.imageIndex(source), nil) as? [CFString: Any],
               let o = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, (1...8).contains(o) {
                orientation = o
            }
            let (w, h) = (CGFloat(image.width), CGFloat(image.height))
            let upright = orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
            return .raster(image, orientation: orientation, upright: upright)
        case nil:
            return nil
        }
    }

    /// The app's preview: each sheet drawn into a bitmap at `pixelsPerMM` (white paper,
    /// background, artwork; no marks), with the marks' automatic colors. The same drawing
    /// code as the PDF, a different destination, and no PDF file to build.
    struct Bitmaps {
        /// Pictures of the sheets asked for, by sheet index.
        var sheets: [Int: CGImage]
        var markColors: [[CGColor]?]
        var failed: [String]
    }

    static func renderBitmaps(_ project: Project, layout: Layout, marks: MarksOutput, sources: [String: Data],
                              pixelsPerMM px: Double, only: Set<Int>? = nil, isCancelled: () -> Bool = { false }) -> Bitmaps {
        let sheet = SheetGeometry(project)
        var drawables: [String: Drawable] = [:]
        var failed: [String] = []
        let used = Set(layout.sheets.flatMap { $0.items.map(\.artwork) })
        for art in project.artwork where used.contains(art.id) {
            if let data = sources[art.id], let d = drawable(data: data, page: art.source.page ?? 1) {
                drawables[art.id] = d
            } else {
                failed.append(art.id)
            }
        }
        let fits = Dictionary(project.artwork.map { ($0.id, Look($0)) }, uniquingKeysWith: { a, _ in a })
        let w = max(1, Int((sheet.width * px).rounded())), h = max(1, Int((sheet.height * px).rounded()))
        var images: [Int: CGImage] = [:]
        var colors: [[CGColor]?] = []
        for (index, page) in layout.sheets.enumerated() {
            if isCancelled() { break }
            // Only the sheets asked for (the preview: the one shown and its neighbors).
            if let only, !only.contains(index) { colors.append(nil); continue }
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { break }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .high
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: px, y: -px)
            drawContent(page, project: project, sheet: sheet, drawables: drawables, fits: fits, in: ctx)
            if let image = ctx.makeImage() { images[index] = image }
            var c: [CGColor]? = nil
            if project.marks.color == "auto", index < marks.sheets.count {
                c = autoColors(marks.sheets[index], page: page, project: project, sheet: sheet, drawables: drawables, fits: fits)
            }
            colors.append(c)
        }
        return Bitmaps(sheets: images, markColors: colors, failed: failed)
    }

    /// Renders the layout. `sources` maps artwork id to its bytes.
    /// `drawMarks: false` leaves the marks out of the PDF (the app's preview draws them
    /// on screen at a visible width) and returns their colors instead.
    static func render(_ project: Project, layout: Layout, marks: MarksOutput, sources: [String: Data],
                       drawMarks: Bool = true, samples: [String: Data]? = nil, progress: ((Double) -> Void)? = nil,
                       isCancelled: () -> Bool = { false }) -> Result {
        let sheet = SheetGeometry(project)
        let k = pointsPerMM
        var media = CGRect(x: 0, y: 0, width: sheet.width * k, height: sheet.height * k)
        let out = NSMutableData()
        let info: [CFString: Any] = [kCGPDFContextCreator: "Repeat & Crop", kCGPDFContextTitle: "Repeat & Crop sheet"]
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &media, info as CFDictionary) else {
            return Result(pdf: Data(), failed: [])
        }

        var drawables: [String: Drawable] = [:]
        var failed: [String] = []
        let used = Set(layout.sheets.flatMap { $0.items.map(\.artwork) })
        for art in project.artwork where used.contains(art.id) {
            if let data = sources[art.id], let d = drawable(data: data, page: art.source.page ?? 1) {
                drawables[art.id] = d
            } else {
                failed.append(art.id)
            }
        }
        let fits = Dictionary(project.artwork.map { ($0.id, Look($0)) }, uniquingKeysWith: { a, _ in a })
        var markColors: [[CGColor]?] = []
        // `auto` colors are sampled from `samples` when given (the app's preview copies:
        // the same picture, far cheaper to draw again).
        var sampled = drawables
        if let samples {
            for (id, data) in samples where drawables[id] != nil {
                if let d = drawable(data: data, page: 1) { sampled[id] = d }
            }
        }

        for (index, page) in layout.sheets.enumerated() {
            ctx.beginPDFPage([kCGPDFContextMediaBox: media] as CFDictionary)
            // Sheet frame: millimeters, origin top-left, y down (§2).
            ctx.saveGState()
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: 0, y: sheet.height)
            ctx.scaleBy(x: 1, y: -1)

            drawContent(page, project: project, sheet: sheet, drawables: drawables, fits: fits, in: ctx)
            if index < marks.sheets.count {
                let segments = marks.sheets[index]
                var colors: [CGColor]? = nil
                if project.marks.color == "auto" {
                    colors = autoColors(segments, page: page, project: project, sheet: sheet, drawables: sampled, fits: fits)
                }
                if drawMarks { strokeMarks(segments, project.marks, colors: colors, in: ctx) } else { markColors.append(colors) }
            }
            ctx.restoreGState()
            ctx.endPDFPage()
            progress?(Double(index + 1) / Double(max(1, layout.sheets.count)))
            if isCancelled() { return Result(pdf: Data(), failed: failed) }
        }
        ctx.closePDF()
        return Result(pdf: out as Data, failed: failed, markColors: markColors)
    }

    /// Background and artwork of one sheet, in the sheet frame (mm, y down).
    private static func drawContent(_ page: Layout.Sheet, project: Project, sheet: SheetGeometry,
                                    drawables: [String: Drawable], fits: [String: Look], in ctx: CGContext) {
        if let bg = project.sheet.background {
            ctx.setFillColor(color(bg))
            ctx.fill(CGRect(x: sheet.margin, y: sheet.margin, width: sheet.printableWidth, height: sheet.printableHeight))
        }
        for item in page.items {
            guard let d = drawables[item.artwork] else { continue }
            var look = fits[item.artwork] ?? Look()
            // §6 *Effective turn*: an artwork without its own turn may be turned to match its box.
            if look.turn == 0, item.autoTurned == true { look.turn = 90 }
            draw(d, item: item, look: look, in: ctx)
        }
    }

    /// `marks.color` = `auto` (§9): draws the sheet at 4 px per mm, then gives each
    /// segment black or white by the luminance under it (widened by 1 mm).
    private static func autoColors(_ segments: [[Double]], page: Layout.Sheet, project: Project, sheet: SheetGeometry,
                                   drawables: [String: Drawable], fits: [String: Look]) -> [CGColor] {
        // 4 px per mm, lowered for very large sheets so the bitmap stays under 64 MP (§13).
        let k = min(4.0, (64_000_000 / max(1, sheet.width * sheet.height)).squareRoot())
        let w = Int((sheet.width * k).rounded(.up)), h = Int((sheet.height * k).rounded(.up))
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1), white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        guard let bmp = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = bmp.data else { return segments.map { _ in black } }
        bmp.setFillColor(white)
        bmp.fill(CGRect(x: 0, y: 0, width: w, height: h))
        bmp.translateBy(x: 0, y: CGFloat(h))
        bmp.scaleBy(x: k, y: -k)
        drawContent(page, project: project, sheet: sheet, drawables: drawables, fits: fits, in: bmp)
        let px = raw.assumingMemoryBound(to: UInt8.self)
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        // Groups: segments that start at one point (the arms of a cross) share a color.
        var groups: [String: [Int]] = [:]
        for (i, s) in segments.enumerated() where s.count == 4 {
            groups["\((s[0] * 100).rounded()),\((s[1] * 100).rounded())", default: []].append(i)
        }
        var colors = segments.map { _ in black }
        for members in groups.values {
            // Pixels whose center lies in any member's rectangle (widened by 1 mm), once each.
            var seen = Set<Int>()
            var r = 0.0, g = 0.0, b = 0.0, n = 0.0
            for i in members {
                let s = segments[i]
                let (l, t) = (min(s[0], s[2]) - 1, min(s[1], s[3]) - 1)
                let (rt, bt) = (max(s[0], s[2]) + 1, max(s[1], s[3]) + 1)
                // Pixel x covers [x/k, (x+1)/k): its center (x + 0.5)/k is inside when l·k − 0.5 ≤ x ≤ rt·k − 0.5.
                let x0 = max(0, Int((l * k - 0.5).rounded(.up))), x1 = min(w - 1, Int((rt * k - 0.5).rounded(.down)))
                let y0 = max(0, Int((t * k - 0.5).rounded(.up))), y1 = min(h - 1, Int((bt * k - 0.5).rounded(.down)))
                guard x0 <= x1, y0 <= y1 else { continue }
                for y in y0...y1 { for x in x0...x1 where seen.insert(y * w + x).inserted {
                    let o = (y * w + x) * 4
                    r += Double(px[o]); g += Double(px[o + 1]); b += Double(px[o + 2]); n += 1
                } }
            }
            guard n > 0 else { continue }
            let L = 0.2126 * linear(r / n / 255) + 0.7152 * linear(g / n / 255) + 0.0722 * linear(b / n / 255)
            for i in members { colors[i] = L > 0.179 ? black : white }
        }
        return colors
    }

    /// How an artwork is drawn into its boxes: its fit and its own turn (§4).
    struct Look {
        var fit: Project.Fit = .cover
        /// Clockwise degrees: 0, 90, 180 or 270.
        var turn = 0
        init() {}
        init(_ art: Project.Artwork) { (fit, turn) = (art.fit, art.quarterTurn) }
    }

    /// One item (§9 placement), in the sheet frame (mm, y down).
    private static func draw(_ d: Drawable, item: Layout.Item, look: Look, in ctx: CGContext) {
        let fit = look.fit
        let (bx, by) = (item.bleed, item.bleedV)
        let placed = CGRect(x: item.x - bx, y: item.y - by, width: item.w + 2 * bx, height: item.h + 2 * by)
        let rotated = item.rotation == 90
        let bw = rotated ? placed.height : placed.width
        let bh = rotated ? placed.width : placed.height
        // The natural size after the artwork's own turn (§9).
        let turned = look.turn % 180 == 90
        let natural = turned ? CGSize(width: d.natural.height, height: d.natural.width) : d.natural
        guard natural.width > 0, natural.height > 0 else { return }
        let scale = fit == .cover ? max(bw / natural.width, bh / natural.height) : min(bw / natural.width, bh / natural.height)
        let tw = natural.width * scale, th = natural.height * scale

        ctx.saveGState()
        ctx.clip(to: placed)
        ctx.translateBy(x: placed.midX, y: placed.midY)
        // In a y-down frame a positive angle turns clockwise: the top edge ends up on the right.
        if rotated { ctx.rotate(by: .pi / 2) }
        if fit == .contain {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: -bw / 2, y: -bh / 2, width: bw, height: bh))
        }
        // The artwork's own turn, clockwise like the layout's; (dw, dh) is its drawn size before it.
        if look.turn != 0 { ctx.rotate(by: CGFloat(look.turn) * .pi / 180) }
        let (dw, dh) = turned ? (th, tw) : (tw, th)
        // Local frame for the artwork: origin bottom-left of the drawn rect, y up.
        ctx.translateBy(x: -dw / 2, y: dh / 2)
        ctx.scaleBy(x: 1, y: -1)
        let rect = CGRect(x: 0, y: 0, width: dw, height: dh)
        ctx.clip(to: rect)

        switch d {
        case .raster(let image, let orientation, _):
            let (W, H) = (dw, dh)
            // Maps the stored image onto the upright rect (EXIF orientation, y up).
            let t: CGAffineTransform
            switch orientation {
            case 2: t = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0)
            case 3: t = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: W, ty: H)
            case 4: t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)
            case 5: t = CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: W, ty: H)
            case 6: t = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: H)
            case 7: t = CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
            case 8: t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: W, ty: 0)
            default: t = .identity
            }
            ctx.concatenate(t)
            let raw = orientation >= 5 ? CGRect(x: 0, y: 0, width: H, height: W) : rect
            ctx.interpolationQuality = .high
            ctx.draw(image, in: raw)

        case .page(let page, let box, let rotation):
            let s = dw / d.natural.width
            ctx.scaleBy(x: s, y: s)
            let (cw, ch) = (box.width, box.height)
            // Page space (relative to the box origin) to the upright, rotated page.
            switch rotation {
            case 90: ctx.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: cw))
            case 180: ctx.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: cw, ty: ch))
            case 270: ctx.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: ch, ty: 0))
            default: break
            }
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.clip(to: box)
            ctx.drawPDFPage(page)

        case .svg(let image, _):
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            image.draw(in: rect)
            NSGraphicsContext.restoreGraphicsState()
        }
        ctx.restoreGState()
    }

    /// Crop marks (§9): butt caps; with outline, every segment in white at 3× first.
    /// `colors`: one per segment for `auto`; nil uses `marks.color`.
    /// `minWidth`: the thinnest line in the context's own units (the preview passes one
    /// screen point), so thin marks stay visible on screen.
    static func strokeMarks(_ segments: [[Double]], _ marks: Project.Marks, colors: [CGColor]? = nil,
                            minWidth: Double = 0, in ctx: CGContext) {
        guard !segments.isEmpty else { return }
        let width = max(marks.weight * 25.4 / 72, minWidth)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1), black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        let fixed = color(marks.color)
        // Group segments by color so the drawing order stays: all outlines, then all marks.
        func path(_ pick: (Int) -> Bool) -> CGPath {
            let p = CGMutablePath()
            for (i, s) in segments.enumerated() where s.count == 4 && pick(i) {
                p.move(to: CGPoint(x: s[0], y: s[1]))
                p.addLine(to: CGPoint(x: s[2], y: s[3]))
            }
            return p
        }
        let isBlack: (Int) -> Bool = { i in colors.map { $0[i] == black } ?? true }
        ctx.saveGState()
        ctx.setLineCap(.butt)
        if marks.outline {
            ctx.setLineWidth(width * 3)
            if colors == nil {
                ctx.setStrokeColor(white); ctx.addPath(path { _ in true }); ctx.strokePath()
            } else {
                ctx.setStrokeColor(white); ctx.addPath(path { isBlack($0) }); ctx.strokePath()
                ctx.setStrokeColor(black); ctx.addPath(path { !isBlack($0) }); ctx.strokePath()
            }
        }
        ctx.setLineWidth(width)
        if colors == nil {
            ctx.setStrokeColor(fixed); ctx.addPath(path { _ in true }); ctx.strokePath()
        } else {
            ctx.setStrokeColor(black); ctx.addPath(path { isBlack($0) }); ctx.strokePath()
            ctx.setStrokeColor(white); ctx.addPath(path { !isBlack($0) }); ctx.strokePath()
        }
        ctx.restoreGState()
    }

    static func color(_ hex: String) -> CGColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return CGColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
