// SVG artwork (spec/SPEC.md §9, "SVG artwork"): detection, natural size and the
// prepared document the renderer draws. Parsed with Foundation's XMLDocument with
// external entities off; scripts, foreignObject, event handlers and external
// references are removed before anything draws it. No network.

import Foundation

enum SVG {
    static let namespace = "http://www.w3.org/2000/svg"
    static let mmPerPx = 25.4 / 96

    struct Document {
        /// Natural size in mm.
        var width: Double
        var height: Double
        /// The document with the root sized to the natural size (in px, with a viewBox)
        /// and the ignored parts removed.
        var prepared: Data
    }

    /// True when the bytes may be XML: a `<` after an optional BOM and whitespace.
    static func looksLikeXML(_ data: Data) -> Bool {
        var bytes = data.prefix(4096)[...]
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard let first = bytes.first(where: { ![0x20, 0x09, 0x0D, 0x0A].contains($0) }) else { return false }
        return first == UInt8(ascii: "<")
    }

    /// The SVG document in `data`, or nil when it isn't SVG or has no usable size.
    static func parse(_ data: Data) -> Document? {
        guard data.count <= ArtworkLimits.maxFileBytes, looksLikeXML(data),
              String(data: data, encoding: .utf8) != nil,
              let doc = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) else { return nil }
        if let declared = doc.characterEncoding?.lowercased(), declared != "utf-8", declared != "utf8" { return nil }
        guard let root = doc.rootElement(), root.localName == "svg", root.uri == namespace else { return nil }

        let viewBox = root.attribute(forName: "viewBox")?.stringValue.flatMap(parseViewBox)
        let w = root.attribute(forName: "width")?.stringValue.flatMap(parseLength)
        let h = root.attribute(forName: "height")?.stringValue.flatMap(parseLength)
        let px: (Double, Double)
        switch (w, h, viewBox) {
        case let (w?, h?, _): px = (w, h)
        case let (w?, nil, vb?): px = (w, w * vb.3 / vb.2)
        case let (nil, h?, vb?): px = (h * vb.2 / vb.3, h)
        case let (nil, nil, vb?): px = (vb.2, vb.3)
        default: return nil
        }
        let limit = Double(ArtworkLimits.maxPixels)
        guard px.0 > 0, px.1 > 0, px.0 <= limit, px.1 <= limit else { return nil }

        sanitize(root)
        root.removeAttribute(forName: "width")
        root.removeAttribute(forName: "height")
        root.addAttribute(XMLNode.attribute(withName: "width", stringValue: number(px.0)) as! XMLNode)
        root.addAttribute(XMLNode.attribute(withName: "height", stringValue: number(px.1)) as! XMLNode)
        if viewBox == nil {
            root.removeAttribute(forName: "viewBox")
            root.addAttribute(XMLNode.attribute(withName: "viewBox", stringValue: "0 0 \(number(px.0)) \(number(px.1))") as! XMLNode)
        }
        return Document(width: px.0 * mmPerPx, height: px.1 * mmPerPx, prepared: doc.xmlData)
    }

    private static func number(_ v: Double) -> String { String(format: "%.6f", v) }

    private static let numberPattern = #"[+-]?(?:[0-9]+|[0-9]+\.[0-9]+|\.[0-9]+)(?:[eE][+-]?[0-9]+)?"#
    private static let lengthRegex = try! NSRegularExpression(pattern: "^(\(numberPattern))(px|pt|pc|mm|cm|in)?$", options: [.caseInsensitive])
    private static let numberRegex = try! NSRegularExpression(pattern: "^\(numberPattern)$")
    private static let trimSet = CharacterSet(charactersIn: " \t\r\n")

    /// A length in px (step 2), or nil when absent.
    static func parseLength(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: trimSet)
        let ns = s as NSString
        guard let m = lengthRegex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              let v = Double(ns.substring(with: m.range(at: 1))) else { return nil }
        let unit = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2)).lowercased()
        let perUnit: Double
        switch unit {
        case "", "px": perUnit = 1
        case "pt": perUnit = 96.0 / 72
        case "pc": perUnit = 16
        case "mm": perUnit = 96 / 25.4
        case "cm": perUnit = 96 / 2.54
        default: perUnit = 96 // in
        }
        let px = v * perUnit
        return px > 0 && px.isFinite ? px : nil
    }

    /// The viewBox (step 3), or nil when absent.
    static func parseViewBox(_ raw: String) -> (Double, Double, Double, Double)? {
        let s = raw.trimmingCharacters(in: trimSet)
        let parts = s.replacingOccurrences(of: #"[ \t\r\n]*,[ \t\r\n]*|[ \t\r\n]+"#, with: "|", options: .regularExpression)
            .split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return nil }
        var v: [Double] = []
        for p in parts {
            guard numberRegex.firstMatch(in: p, range: NSRange(location: 0, length: (p as NSString).length)) != nil,
                  let d = Double(p), d.isFinite else { return nil }
            v.append(d)
        }
        return v[2] > 0 && v[3] > 0 ? (v[0], v[1], v[2], v[3]) : nil
    }

    /// Removes what step 6 ignores: script and foreignObject elements, on… attributes,
    /// and references to anything but this document or a data: URI.
    private static func sanitize(_ element: XMLElement) {
        for attr in element.attributes ?? [] {
            let name = (attr.localName ?? attr.name ?? "").lowercased()
            let value = (attr.stringValue ?? "").trimmingCharacters(in: trimSet).lowercased()
            if name.hasPrefix("on") || (name == "href" && !value.hasPrefix("#") && !value.hasPrefix("data:")) {
                element.removeAttribute(forName: attr.name ?? "")
            }
        }
        for child in element.children ?? [] {
            guard let e = child as? XMLElement else { continue }
            let local = (e.localName ?? "").lowercased()
            if local == "script" || local == "foreignobject" {
                e.detach()
            } else {
                sanitize(e)
            }
        }
    }
}
