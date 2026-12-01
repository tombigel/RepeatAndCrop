// The solid colour around an artwork's edges, if it has one (UX direction: match the
// background to the artwork edges). Draws a small copy of the artwork and checks the
// outermost ring of pixels.

import AppKit
import CoreGraphics
import ImageIO

enum EdgeColor {
    /// Side of the small copy, in pixels.
    static let size = 48
    /// Largest difference in any channel (0–255) for the edge to count as one colour.
    static let tolerance = 10

    /// "#RRGGBB" when every edge pixel is opaque and the same colour within the tolerance.
    static func of(data: Data, page: Int = 1) -> String? {
        guard let image = thumbnail(data: data, page: page) else { return nil }
        let w = size, h = size
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = ctx.data else { return nil }
        let px = raw.assumingMemoryBound(to: UInt8.self)
        var samples: [(Int, Int, Int)] = []
        for i in 0..<w {
            for (x, y) in [(i, 0), (i, h - 1), (0, i), (w - 1, i)] {
                let o = (y * w + x) * 4
                if px[o + 3] < 250 { return nil } // transparent edges: no colour to match
                samples.append((Int(px[o]), Int(px[o + 1]), Int(px[o + 2])))
            }
        }
        let n = Double(samples.count)
        let avg = (samples.map(\.0).reduce(0, +), samples.map(\.1).reduce(0, +), samples.map(\.2).reduce(0, +))
        let mean = (Int((Double(avg.0) / n).rounded()), Int((Double(avg.1) / n).rounded()), Int((Double(avg.2) / n).rounded()))
        for s in samples where abs(s.0 - mean.0) > tolerance || abs(s.1 - mean.1) > tolerance || abs(s.2 - mean.2) > tolerance {
            _ = s
            return nil
        }
        return String(format: "#%02X%02X%02X", mean.0, mean.1, mean.2)
    }

    /// True when two colours are within the tolerance.
    static func same(_ a: String, _ b: String) -> Bool {
        guard let x = Int(a.dropFirst(), radix: 16), let y = Int(b.dropFirst(), radix: 16) else { return false }
        return [16, 8, 0].allSatisfy { abs((x >> $0) & 0xFF - (y >> $0) & 0xFF) <= tolerance }
    }

    /// Near white: matching it changes nothing worth a notification.
    static func isWhite(_ hex: String) -> Bool { same(hex, "#FFFFFF") }

    /// A small upright image of the artwork (about 192 px on its long side).
    static func thumbnail(data: Data, page: Int) -> CGImage? {
        switch Inspector.kind(of: data) {
        case .image:
            // Within the §13 pixel limits before anything is decoded.
            guard let (w, h) = Inspector.pixelSize(of: data), w <= Double(ArtworkLimits.maxPixels), h <= Double(ArtworkLimits.maxPixels),
                  w * h <= ArtworkLimits.maxArea, let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: size * 4]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        case .pdf:
            guard let p = Inspector.pdfPage(data: data, page: page) else { return nil }
            var box = p.getBoxRect(.cropBox)
            if box.isEmpty { box = p.getBoxRect(.mediaBox) }
            let side = CGFloat(size * 4)
            guard !box.isEmpty, let ctx = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: Int(side) * 4,
                                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            ctx.scaleBy(x: side / box.width, y: side / box.height)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.drawPDFPage(p)
            return ctx.makeImage()
        case .svg:
            guard let doc = SVG.parse(data), let image = NSImage(data: doc.prepared) else { return nil }
            var rect = CGRect(x: 0, y: 0, width: size * 4, height: size * 4)
            return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        case nil:
            return nil
        }
    }
}
