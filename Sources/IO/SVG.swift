// SVG artwork (spec/SPEC.md §9, "SVG artwork"): detection, natural size, the step 8
// checks (warnings, embedded image dpi) and the prepared document the renderer draws.
// Entities are checked first (SVGEntities.swift), then parsed with Foundation's
// XMLDocument with external entities off; scripts, foreignObject, event handlers and
// external references are removed before anything draws it. No network.

import Foundation

enum SVG {
    static let namespace = "http://www.w3.org/2000/svg"
    static let xlinkNamespace = "http://www.w3.org/1999/xlink"
    static let mmPerPx = 25.4 / 96

    struct Document {
        /// Natural size in mm.
        var width: Double
        var height: Double
        /// The document with the root sized to the natural size (in px, with a viewBox)
        /// and the ignored parts removed.
        var prepared: Data
        /// Lowest dpi of the checked embedded images at the natural size (step 8).
        var imageDpi: Double?
        /// `svg_text` and `svg_content_removed` as step 8 finds them.
        var warnings: [Layout.WarningCode]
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
        guard data.count <= ArtworkLimits.maxSVGBytes, looksLikeXML(data),
              String(data: data, encoding: .utf8) != nil, SVGEntities.allowed(data), let prepared = SVGDepth.prepared(data),
              let doc = try? XMLDocument(data: prepared, options: [.nodeLoadExternalEntitiesNever]) else { return nil }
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
        guard px.0 > 0, px.1 > 0, px.0 <= limit, px.1 <= limit, px.0 * px.1 <= ArtworkLimits.maxArea else { return nil }

        // §9 step 8: use instances and embedded images within the limits.
        guard SVGLimits.ok(root) else { return nil }
        let warnings = checkWarnings(root)
        let dpi = imageDpi(root: root, natural: px, viewBox: viewBox)
        sanitize(root)
        root.removeAttribute(forName: "width")
        root.removeAttribute(forName: "height")
        root.addAttribute(XMLNode.attribute(withName: "width", stringValue: number(px.0)) as! XMLNode)
        root.addAttribute(XMLNode.attribute(withName: "height", stringValue: number(px.1)) as! XMLNode)
        if viewBox == nil {
            root.removeAttribute(forName: "viewBox")
            root.addAttribute(XMLNode.attribute(withName: "viewBox", stringValue: "0 0 \(number(px.0)) \(number(px.1))") as! XMLNode)
        }
        return Document(width: px.0 * mmPerPx, height: px.1 * mmPerPx, prepared: doc.xmlData,
                        imageDpi: dpi, warnings: warnings)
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

    // MARK: - Step 8 checks

    private static func isSVG(_ e: XMLElement, _ local: String) -> Bool {
        e.uri == namespace && e.localName == local
    }

    /// An attribute's namespace, or nil when it has none.
    private static func namespaceOf(_ attr: XMLNode) -> String? {
        guard let uri = attr.uri, !uri.isEmpty else { return nil }
        return uri
    }

    /// The `href` attribute without a namespace, then the XLink one.
    private static func hrefs(_ e: XMLElement) -> (plain: String?, xlink: String?) {
        var plain: String?, xlink: String?
        for attr in e.attributes ?? [] where (attr.localName ?? attr.name) == "href" {
            switch namespaceOf(attr) {
            case nil where attr.prefix?.isEmpty ?? true: plain = attr.stringValue ?? ""
            case xlinkNamespace?: xlink = attr.stringValue ?? ""
            default: break
            }
        }
        return (plain, xlink)
    }

    private static func isLocalOrData(_ value: String) -> Bool {
        let v = value.trimmingCharacters(in: trimSet).lowercased()
        return v.hasPrefix("#") || v.hasPrefix("data:")
    }

    /// `svg_text` and `svg_content_removed` (step 8), in document order of first finding.
    /// SMIL animation elements (lower-cased local names); removed (§9 step 6).
    static let animationElements: Set<String> = ["animate", "set", "animatetransform", "animatemotion", "animatecolor", "discard"]

    /// CSS that §9 step 6 removes: url() with anything but #id, animation properties,
    /// @keyframes — in a style attribute, a presentation attribute, or a style element.
    static func hasCSSRemovals(_ e: XMLElement) -> Bool {
        var texts = (e.attributes ?? []).compactMap { $0.stringValue }
        if (e.localName ?? "").lowercased() == "style" { texts.append(e.stringValue ?? "") }
        for t in texts {
            let l = t.lowercased()
            if l.contains("@keyframes") || l.range(of: #"(^|[;{\s])animation(-[a-z-]+)?\s*:"#, options: .regularExpression) != nil { return true }
            if let re = try? NSRegularExpression(pattern: #"url\(\s*['"]?\s*(?!#)"#, options: .caseInsensitive),
               re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil { return true }
        }
        return false
    }

    /// A `filter` attribute or style declaration.
    static func hasFilterProperty(_ e: XMLElement) -> Bool {
        if e.attribute(forName: "filter") != nil { return true }
        guard let style = e.attribute(forName: "style")?.stringValue?.lowercased() else { return false }
        return style.split(separator: ";").contains { $0.split(separator: ":", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) == "filter" }
    }

    /// A data: URI that isn't JPEG or PNG (an SVG or anything else nested in an image).
    static func isUnsupportedDataImage(_ href: String) -> Bool {
        let raw = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.lowercased().hasPrefix("data:"), let comma = raw.firstIndex(of: ",") else { return false }
        // Judge by the bytes, not the label: only JPEG and PNG stay.
        let header = raw[..<comma].lowercased()
        let payload = String(raw[raw.index(after: comma)...])
        let bytes: Data? = header.contains(";base64")
            ? Data(base64Encoded: String(payload.prefix(64).filter { !$0.isWhitespace }).padding(toLength: 64, withPad: "=", startingAt: 0))
                ?? Data(base64Encoded: String(payload.filter { !$0.isWhitespace }))
            : payload.removingPercentEncoding.map { Data($0.utf8) }
        guard let b = bytes, b.count >= 4 else { return true }
        let jpeg = b.starts(with: [0xFF, 0xD8, 0xFF]), png = b.starts(with: [0x89, 0x50, 0x4E, 0x47])
        return !(jpeg || png)
    }

    static func checkWarnings(_ root: XMLElement) -> [Layout.WarningCode] {
        var text = false, removed = false
        func visit(_ e: XMLElement) {
            if isSVG(e, "text") { text = true }
            if isSVG(e, "script") || isSVG(e, "foreignObject") || isSVG(e, "filter") { removed = true }
            if animationElements.contains((e.localName ?? "").lowercased()) { removed = true }
            if hasCSSRemovals(e) { removed = true }
            if hasFilterProperty(e) { removed = true }
            if (e.localName ?? "") == "image", [hrefs(e).plain, hrefs(e).xlink].compactMap({ $0 }).contains(where: isUnsupportedDataImage) { removed = true }
            for attr in e.attributes ?? [] where namespaceOf(attr) == nil && (attr.prefix?.isEmpty ?? true) {
                if (attr.localName ?? attr.name ?? "").lowercased().hasPrefix("on") { removed = true }
            }
            let (plain, xlink) = hrefs(e)
            for h in [plain, xlink].compactMap({ $0 }) where !isLocalOrData(h) { removed = true }
            for child in e.children ?? [] { if let c = child as? XMLElement { visit(c) } }
        }
        visit(root)
        var out: [Layout.WarningCode] = []
        if text { out.append(.svgText) }
        if removed { out.append(.svgContentRemoved) }
        return out
    }

    private static let excludedAncestors: Set<String> = ["defs", "symbol", "pattern", "mask", "clipPath", "marker", "svg"]

    /// `imageDpi` (step 8): the lowest dpi of the checked images at the natural size.
    static func imageDpi(root: XMLElement, natural: (Double, Double), viewBox: (Double, Double, Double, Double)?) -> Double? {
        let (W, H) = natural
        let sx = W / (viewBox?.2 ?? W), sy = H / (viewBox?.3 ?? H)
        var words = (root.attribute(forName: "preserveAspectRatio")?.stringValue ?? "")
            .split(whereSeparator: { " \t\r\n".contains($0) }).map(String.init)
        if words.first == "defer" { words.removeFirst() }
        let f: Double
        if words.first == "none" { f = sx * sy }
        else if words.contains("slice") { f = pow(max(sx, sy), 2) }
        else { f = pow(min(sx, sy), 2) }

        var lowest: Double?
        // det is nil once a transform on the way down can't be read.
        func visit(_ e: XMLElement, det parentDet: Double?) {
            let det = parentDet.flatMap { d in transformDeterminant(e.attribute(forName: "transform")?.stringValue).map { d * $0 } }
            if isSVG(e, "image"), let det, let dpi = dpi(of: e, det: det, f: f) {
                lowest = min(lowest ?? dpi, dpi)
            }
            for child in e.children ?? [] {
                guard let c = child as? XMLElement else { continue }
                if c.uri == namespace, let local = c.localName, excludedAncestors.contains(local) { continue }
                visit(c, det: det)
            }
        }
        visit(root, det: 1)
        return lowest
    }

    private static func dpi(of image: XMLElement, det: Double, f: Double) -> Double? {
        let (plain, xlink) = hrefs(image)
        guard det != 0, let ref = plain ?? xlink else { return nil }
        let value = ref.trimmingCharacters(in: trimSet)
        guard value.lowercased().hasPrefix("data:"), let comma = value.firstIndex(of: ",") else { return nil }
        let header = value[..<comma].lowercased()
        guard header.contains(";base64"),
              let bytes = Data(base64Encoded: String(value[value.index(after: comma)...]), options: .ignoreUnknownCharacters),
              let size = Inspector.pixelSize(of: bytes) else { return nil }
        let (pw, ph) = size
        let wAttr = image.attribute(forName: "width")?.stringValue.flatMap(parseLength)
        let hAttr = image.attribute(forName: "height")?.stringValue.flatMap(parseLength)
        let w: Double, h: Double
        switch (wAttr, hAttr) {
        case let (w0?, h0?): (w, h) = (w0, h0)
        case let (w0?, nil): (w, h) = (w0, w0 * ph / pw)
        case let (nil, h0?): (w, h) = (h0 * pw / ph, h0)
        case (nil, nil): (w, h) = (pw, ph)
        }
        let area = w * h * abs(det) * f
        guard area > 0, area.isFinite else { return nil }
        return 96 * (pw * ph / area).squareRoot()
    }

    /// Step 2's number; the longer alternatives first, since the match is not anchored at the end.
    private static let transformNumber = try! NSRegularExpression(pattern: #"[+-]?(?:[0-9]+\.[0-9]+|[0-9]+|\.[0-9]+)(?:[eE][+-]?[0-9]+)?"#)

    /// The determinant of a transform list (step 8): 1 when absent, nil when it can't be read.
    static func transformDeterminant(_ raw: String?) -> Double? {
        guard let raw else { return 1 }
        let chars = Array(raw.unicodeScalars)
        var p = 0
        func isWS(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\r" || c == "\n" }
        func skipWS() { while p < chars.count && isWS(chars[p]) { p += 1 } }
        /// Whitespace and/or one comma; false when there is neither.
        func separator() -> Bool {
            let start = p
            skipWS()
            if p < chars.count && chars[p] == "," { p += 1; skipWS() }
            return p > start
        }
        func number() -> Double? {
            let rest = String(String.UnicodeScalarView(chars[p...]))
            let ns = rest as NSString
            guard let m = transformNumber.firstMatch(in: rest, options: .anchored, range: NSRange(location: 0, length: ns.length)),
                  let v = Double(ns.substring(with: m.range)), v.isFinite else { return nil }
            p += m.range.length // ASCII only, so UTF-16 length = scalars
            return v
        }
        var det = 1.0
        skipWS()
        var first = true
        while p < chars.count {
            if !first { guard separator(), p < chars.count else { return nil } }
            first = false
            var name = ""
            while p < chars.count, (chars[p] >= "a" && chars[p] <= "z") || (chars[p] >= "A" && chars[p] <= "Z") {
                name.unicodeScalars.append(chars[p]); p += 1
            }
            skipWS()
            guard p < chars.count, chars[p] == "(" else { return nil }
            p += 1
            skipWS()
            var args: [Double] = []
            while p < chars.count, chars[p] != ")" {
                guard let v = number() else { return nil }
                args.append(v)
                let before = p
                let separated = separator()
                let comma = chars[before..<p].contains(",")
                guard p < chars.count, chars[p] == ")" ? !comma : separated else { return nil }
            }
            guard p < chars.count else { return nil }
            p += 1 // )
            switch (name, args.count) {
            case ("matrix", 6): det *= args[0] * args[3] - args[1] * args[2]
            case ("scale", 1): det *= args[0] * args[0]
            case ("scale", 2): det *= args[0] * args[1]
            case ("translate", 1), ("translate", 2), ("rotate", 1), ("rotate", 3), ("skewX", 1), ("skewY", 1): break
            default: return nil
            }
            // Whitespace after the last function is allowed.
            let save = p
            skipWS()
            if p < chars.count { p = save }
        }
        return det
    }

    /// Removes what step 6 ignores: script and foreignObject elements, on… attributes,
    /// and references to anything but this document or a data: URI.
    private static func sanitize(_ element: XMLElement) {
        for attr in element.attributes ?? [] {
            let name = (attr.localName ?? attr.name ?? "").lowercased()
            let value = (attr.stringValue ?? "").trimmingCharacters(in: trimSet).lowercased()
            if name.hasPrefix("on") || (name == "href" && !value.hasPrefix("#") && !value.hasPrefix("data:")) {
                element.removeAttribute(forName: attr.name ?? "")
            } else if value.contains("url(") || value.contains("@import") || value.contains("animation"), let raw = attr.stringValue {
                // style="…", fill="url(…)": only same-document and data: references stay.
                attr.stringValue = cleanCSS(raw)
            }
        }
        // Filters (unbounded drawing time) go: the attribute, and style declarations.
        element.removeAttribute(forName: "filter")
        if let style = element.attribute(forName: "style")?.stringValue, style.lowercased().contains("filter") {
            let kept = style.split(separator: ";").filter {
                !$0.split(separator: ":", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() == "filter" }!
            }
            element.attribute(forName: "style")?.stringValue = kept.joined(separator: ";")
        }
        for child in element.children ?? [] {
            guard let e = child as? XMLElement else {
                // Text inside <style>: the same CSS cleaning.
                if (element.localName ?? "").lowercased() == "style", let text = child.stringValue,
                   text.lowercased().contains("url(") || text.lowercased().contains("@import") || text.lowercased().contains("animation") || text.lowercased().contains("@keyframes") {
                    child.stringValue = cleanCSS(text)
                }
                continue
            }
            let local = (e.localName ?? "").lowercased()
            let dataImage = local == "image" && [hrefs(e).plain, hrefs(e).xlink].compactMap { $0 }.contains(where: isUnsupportedDataImage)
            if local == "script" || local == "foreignobject" || local == "filter" || dataImage || animationElements.contains(local) {
                e.detach()
            } else {
                sanitize(e)
            }
        }
    }

    /// Defense in depth (§9 step 6): CSS `url(…)` that isn't `#…` or `data:` becomes
    /// `url(#none)`, and `@import` rules are dropped. The renderers fetch nothing anyway.
    static func cleanCSS(_ css: String) -> String {
        var out = css
        if let re = try? NSRegularExpression(pattern: #"url\(\s*(['"]?)\s*(?!#)[^)]*\)?"#, options: .caseInsensitive) {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "url(#none)")
        }
        if let re = try? NSRegularExpression(pattern: #"@import[^;]*;?"#, options: .caseInsensitive) {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        }
        // Animation: @keyframes blocks and animation… declarations.
        if let re = try? NSRegularExpression(pattern: #"@keyframes[^{]*\{(?:[^{}]*\{[^}]*\})*[^}]*\}"#, options: .caseInsensitive) {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        }
        if let re = try? NSRegularExpression(pattern: #"animation(-[a-z-]+)?\s*:[^;}]*;?"#, options: .caseInsensitive) {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        }
        return out
    }
}
