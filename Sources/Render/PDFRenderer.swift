// The render operation (spec/SPEC.md §9) with Core Graphics. JPEG bytes go into the
// PDF as is (DCT passthrough), PNG losslessly, PDF artwork as vector pages, SVG as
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
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            let isJPEG = data.starts(with: [0xFF, 0xD8, 0xFF])
            // These initialisers keep the original encoding, so a PDF context writes JPEG
            // bytes unchanged and PNG losslessly.
            let image = isJPEG
                ? CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                : CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            guard let image, image.width <= ArtworkLimits.maxPixels, image.height <= ArtworkLimits.maxPixels else { return nil }
            var orientation = 1
            if let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
               let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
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

    /// Renders the layout. `sources` maps artwork id to its bytes.
    static func render(_ project: Project, layout: Layout, marks: MarksOutput, sources: [String: Data]) -> Result {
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
        let fits = Dictionary(project.artwork.map { ($0.id, $0.fit) }, uniquingKeysWith: { a, _ in a })

        for (index, page) in layout.sheets.enumerated() {
            ctx.beginPDFPage([kCGPDFContextMediaBox: media] as CFDictionary)
            // Sheet frame: millimetres, origin top-left, y down (§2).
            ctx.saveGState()
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: 0, y: sheet.height)
            ctx.scaleBy(x: 1, y: -1)

            if let bg = project.sheet.background {
                ctx.setFillColor(color(bg))
                ctx.fill(CGRect(x: sheet.margin, y: sheet.margin, width: sheet.printableWidth, height: sheet.printableHeight))
            }
            for item in page.items {
                guard let d = drawables[item.artwork] else { continue }
                draw(d, item: item, fit: fits[item.artwork] ?? .cover, in: ctx)
            }
            if index < marks.sheets.count {
                strokeMarks(marks.sheets[index], project.marks, in: ctx)
            }
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return Result(pdf: out as Data, failed: failed)
    }

    /// One item (§9 placement), in the sheet frame (mm, y down).
    private static func draw(_ d: Drawable, item: Layout.Item, fit: Project.Fit, in ctx: CGContext) {
        let b = item.bleed
        let placed = CGRect(x: item.x - b, y: item.y - b, width: item.w + 2 * b, height: item.h + 2 * b)
        let rotated = item.rotation == 90
        let bw = rotated ? placed.height : placed.width
        let bh = rotated ? placed.width : placed.height
        let natural = d.natural
        guard natural.width > 0, natural.height > 0 else { return }
        let scale = fit == .cover ? max(bw / natural.width, bh / natural.height) : min(bw / natural.width, bh / natural.height)
        let dw = natural.width * scale, dh = natural.height * scale

        ctx.saveGState()
        ctx.clip(to: placed)
        ctx.translateBy(x: placed.midX, y: placed.midY)
        // In a y-down frame a positive angle turns clockwise: the top edge ends up on the right.
        if rotated { ctx.rotate(by: .pi / 2) }
        if fit == .contain {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: -bw / 2, y: -bh / 2, width: bw, height: bh))
        }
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
            let s = dw / natural.width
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
    private static func strokeMarks(_ segments: [[Double]], _ marks: Project.Marks, in ctx: CGContext) {
        guard !segments.isEmpty else { return }
        let width = marks.weight * 25.4 / 72
        let path = CGMutablePath()
        for s in segments where s.count == 4 {
            path.move(to: CGPoint(x: s[0], y: s[1]))
            path.addLine(to: CGPoint(x: s[2], y: s[3]))
        }
        ctx.saveGState()
        ctx.setLineCap(.butt)
        if marks.outline {
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.setLineWidth(width * 3)
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.setStrokeColor(color(marks.color))
        ctx.setLineWidth(width)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func color(_ hex: String) -> CGColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return CGColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
