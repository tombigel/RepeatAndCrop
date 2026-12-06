// Other output formats (spec/SPEC.md §9.1): a smaller PDF with raster artwork scaled
// down to a resolution, and one image per sheet. Used by the app's Export and by the
// CLI's --format.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum OutputFormat: String, CaseIterable {
    case pdf, pdfSmall = "pdf-small", png, jpeg, tiff

    var type: UTType {
        switch self {
        case .pdf, .pdfSmall: return .pdf
        case .png: return .png
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        }
    }

    var isImage: Bool { self == .png || self == .jpeg || self == .tiff }
    static let dpiRange = 72...1200

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: Rules

    /// §9.1: pixel size of a `w × h` mm sheet at `dpi`.
    static func imageSize(w: Double, h: Double, dpi: Int) -> (Int, Int) {
        (Int((w * Double(dpi) / 25.4).rounded()), Int((h * Double(dpi) / 25.4).rounded()))
    }

    /// §9.1: the scale an artwork of `px` pixels needs for artwork boxes `boxes` (mm, in
    /// the artwork's own orientation) at `dpi`.
    static func scale(px: (w: Double, h: Double), boxes: [(w: Double, h: Double)], dpi: Int) -> Double {
        let d = Double(dpi) / 25.4
        return boxes.map { max($0.w * d / px.w, $0.h * d / px.h) }.max() ?? 1
    }

    /// Scaled when the needed scale is below 1 / 1.1.
    static func isScaled(_ scale: Double) -> Bool { scale < 1 / 1.1 }

    // MARK: Writing

    /// Writes `format` to `url`: images of several sheets go to the numbered names.
    /// Returns the files written.
    @discardableResult
    static func write(_ format: OutputFormat, dpi: Int, project: Project, layout: Layout, marks: MarksOutput,
                      sources: [String: Data], samples: [String: Data]? = nil, to url: URL, printPDF: Data? = nil,
                      progress: ((Double) -> Void)? = nil, isCancelled: () -> Bool = { false }) throws -> [URL] {
        /// The print PDF: the one given (already built), or rendered now.
        func pdf(_ sources: [String: Data], share: Double) throws -> Data {
            if let printPDF { return printPDF }
            let r = PDFRenderer.render(project, layout: layout, marks: marks, sources: sources, samples: samples,
                                       progress: { progress?($0 * share) }, isCancelled: isCancelled)
            if isCancelled() { throw CancellationError() }
            guard !r.pdf.isEmpty else { throw Failure(message: "the sheets couldn't be drawn") }
            return r.pdf
        }
        switch format {
        case .pdf:
            try pdf(sources, share: 1).write(to: url, options: .atomic)
            return [url]
        case .pdfSmall:
            let small = smaller(sources, layout: layout, dpi: dpi, sideways: Set(project.artwork.filter(\.isTurnedSideways).map(\.id)))
            let r = PDFRenderer.render(project, layout: layout, marks: marks, sources: small, samples: samples,
                                       progress: progress, isCancelled: isCancelled)
            if isCancelled() { throw CancellationError() }
            try r.pdf.write(to: url, options: .atomic)
            return [url]
        case .png, .jpeg, .tiff:
            let pdf = try pdf(sources, share: 0.5)
            guard let doc = CGDataProvider(data: pdf as CFData).flatMap(CGPDFDocument.init) else {
                throw Failure(message: "the sheets couldn't be drawn")
            }
            let count = doc.numberOfPages
            var out: [URL] = []
            for n in 1...max(1, count) {
                guard let page = doc.page(at: n), let image = raster(page, dpi: dpi) else {
                    throw Failure(message: "sheet \(n) couldn't be drawn")
                }
                let target = count == 1 ? url : numbered(url, n)
                try save(image, as: format.type, dpi: dpi, to: target)
                out.append(target)
                progress?(0.5 + 0.5 * Double(n) / Double(max(1, count)))
                if isCancelled() { throw CancellationError() }
            }
            return out
        }
    }

    /// §9.1 pdf-small: raster artwork with more pixels than it needs, scaled down and
    /// re-encoded (JPEG, PNG with alpha), kept only when smaller (HEIF: always).
    /// `sideways`: artworks with their own turn of 90 or 270 (§4), whose pixel size swaps.
    /// Items turned to match their box (`autoTurned`, §6) swap their box instead.
    static func smaller(_ sources: [String: Data], layout: Layout, dpi: Int, sideways: Set<String> = []) -> [String: Data] {
        var boxes: [String: [(w: Double, h: Double)]] = [:]
        for item in layout.sheets.flatMap(\.items) {
            let (w, h) = (item.w + 2 * item.bleed, item.h + 2 * item.bleedV)
            // In the artwork's own orientation: swapped back for rotation 90, and swapped again
            // for an artwork turned to match its box (§6), which is the same as swapping its pixels.
            let swapped = (item.rotation % 180 != 0) != (item.autoTurned == true)
            boxes[item.artwork, default: []].append(swapped ? (h, w) : (w, h))
        }
        var out = sources
        for (id, data) in sources {
            guard let list = boxes[id],
                  let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let format = Inspector.imageFormat(of: data),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, Inspector.imageIndex(src), nil) as? [CFString: Any],
                  let rawW = props[kCGImagePropertyPixelWidth] as? Double,
                  let rawH = props[kCGImagePropertyPixelHeight] as? Double, rawW > 0, rawH > 0 else { continue }
            // Upright after EXIF orientation (5–8 turn it a quarter).
            let turned = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            // Then turned by the artwork's own turn.
            let px = turned != sideways.contains(id) ? (w: rawH, h: rawW) : (w: rawW, h: rawH)
            let s = scale(px: px, boxes: list, dpi: dpi)
            guard isScaled(s) else { continue }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int((max(px.w, px.h) * s).rounded()),
            ]
            guard let small = CGImageSourceCreateThumbnailAtIndex(src, Inspector.imageIndex(src), options as CFDictionary) else { continue }
            // A decoded HEIF gets an alpha channel either way: it counts only when used.
            let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(small.alphaInfo)
                && (format != .heif || ArtworkCheck.hasTransparency(small))
            let encoded = NSMutableData()
            let outType = alpha ? UTType.png : UTType.jpeg
            guard let dest = CGImageDestinationCreateWithData(encoded, outType.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
            // HEIF is always replaced: the PDF holds it decoded, far larger than its file (§9.1).
            if CGImageDestinationFinalize(dest), encoded.length < data.count || format == .heif { out[id] = encoded as Data }
        }
        return out
    }

    /// One PDF page drawn at `dpi` on white, sRGB.
    static func raster(_ page: CGPDFPage, dpi: Int) -> CGImage? {
        let box = page.getBoxRect(.mediaBox)
        let scale = Double(dpi) / 72
        let (w, h) = imageSize(w: box.width * 25.4 / 72, h: box.height * 25.4 / 72, dpi: dpi)
        guard w > 0, h > 0, w * h <= 400_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    static func save(_ image: CGImage, as type: UTType, dpi: Int, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw Failure(message: "\(url.lastPathComponent) couldn't be created")
        }
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if type == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = 0.92 }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure(message: "\(url.lastPathComponent) couldn't be written") }
    }

    /// "sheets.png" → "sheets-2.png".
    static func numbered(_ url: URL, _ n: Int) -> URL {
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        return url.deletingLastPathComponent().appendingPathComponent("\(base)-\(n)").appendingPathExtension(ext)
    }
}
