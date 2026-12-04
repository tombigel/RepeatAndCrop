// The inspect operation (spec/SPEC.md §5) with the §13 limits. Reads only headers:
// image pixel sizes (JPEG, PNG, HEIF) through ImageIO, PDF page sizes through Core Graphics, SVG
// natural sizes, warnings and embedded image dpi from the parsed document (SVG.swift).
// No network, no scripts.

import CoreGraphics
import Foundation
import ImageIO

enum ArtworkLimits {
    static let maxFileBytes = 200 * 1024 * 1024
    static let maxSVGBytes = 20 * 1024 * 1024
    static let maxPixels = 50_000
    /// §13: width × height at most 400 million pixels (decompression bombs).
    static let maxArea = 400_000_000.0
    static let maxPDFPages = 500
}

enum Inspector {
    enum Kind { case pdf, image, svg }

    /// Raster formats (spec §5 *Artwork formats*).
    enum ImageFormat: String { case jpeg, png, heif }

    /// Sniffs the file type from its first bytes; never trusts the extension.
    static func kind(of data: Data) -> Kind? {
        if data.starts(with: Array("%PDF-".utf8)) { return .pdf }
        if imageFormat(of: data) != nil { return .image }
        if SVG.looksLikeXML(data) { return .svg }
        return nil
    }

    /// HEIF major brands (§5): bytes 4–7 are `ftyp`, bytes 8–11 one of these.
    private static let heifBrands: Set<String> = ["heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1"]

    /// JPEG, PNG or HEIF, from the first bytes.
    static func imageFormat(of data: Data) -> ImageFormat? {
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        guard data.count >= 12 else { return nil }
        let start = data.startIndex
        guard data[(start + 4)..<(start + 8)].elementsEqual("ftyp".utf8),
              let brand = String(bytes: data[(start + 8)..<(start + 12)], encoding: .ascii),
              heifBrands.contains(brand) else { return nil }
        return .heif
    }

    /// The image ImageIO should read: a HEIF file's primary image (§5), else the first.
    static func imageIndex(_ source: CGImageSource) -> Int {
        let primary = CGImageSourceGetPrimaryImageIndex(source)
        return primary < CGImageSourceGetCount(source) ? primary : 0
    }

    /// Reads a file within the size limit. Nil for anything that is not a regular file.
    static func read(url: URL) -> Data? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attributes[.type] as? FileAttributeType) == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= ArtworkLimits.maxFileBytes else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// `ArtworkInfo` for one artwork's bytes, or nil when they cannot be read within the limits.
    static func inspect(data: Data, id: String, page: Int = 1) -> ArtworkInfo? {
        guard data.count <= ArtworkLimits.maxFileBytes else { return nil }
        switch kind(of: data) {
        case .pdf: return inspectPDF(data: data, id: id, page: page)
        case .image: return inspectImage(data: data, id: id)
        case .svg:
            guard data.count <= ArtworkLimits.maxSVGBytes, let svg = SVG.parse(data) else { return nil }
            return ArtworkInfo(id: id, kind: .vector, pageWidth: svg.width, pageHeight: svg.height,
                               imageDpi: svg.imageDpi, warnings: svg.warnings.isEmpty ? nil : svg.warnings)
        case nil: return nil
        }
    }

    private static func inspectImage(data: Data, id: String) -> ArtworkInfo? {
        guard let size = pixelSize(of: data), size.0 <= Double(ArtworkLimits.maxPixels), size.1 <= Double(ArtworkLimits.maxPixels),
              size.0 * size.1 <= ArtworkLimits.maxArea else { return nil }
        return ArtworkInfo(id: id, kind: .raster, pixelWidth: size.0, pixelHeight: size.1)
    }

    /// A JPEG's, PNG's or HEIF's pixel size, upright after its EXIF orientation (HEIF's
    /// irot/imir come through ImageIO as one). Reads the header only.
    static func pixelSize(of data: Data) -> (Double, Double)? {
        guard kind(of: data) == .image else { return nil }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetCount(source) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, imageIndex(source), options) as? [CFString: Any],
              var w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              var h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              w >= 1, h >= 1 else { return nil }
        // EXIF orientations 5–8 turn the image a quarter turn.
        if let o = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, (5...8).contains(o) { swap(&w, &h) }
        return (w, h)
    }

    static func pdfPage(data: Data, page: Int) -> CGPDFPage? {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              !doc.isEncrypted || doc.isUnlocked,
              doc.numberOfPages >= 1, doc.numberOfPages <= ArtworkLimits.maxPDFPages,
              page >= 1, page <= doc.numberOfPages else { return nil }
        return doc.page(at: page)
    }

    private static func inspectPDF(data: Data, id: String, page: Int) -> ArtworkInfo? {
        guard let p = pdfPage(data: data, page: page) else { return nil }
        let box = p.getBoxRect(.cropBox)
        var (w, h) = (box.width * 25.4 / 72, box.height * 25.4 / 72)
        if abs(p.rotationAngle) % 180 == 90 { swap(&w, &h) }
        guard w > 0, h > 0 else { return nil }
        return ArtworkInfo(id: id, kind: .vector, pageWidth: w, pageHeight: h)
    }
}
