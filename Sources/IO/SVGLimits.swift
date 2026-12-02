// §9 step 8 limits checked on the parsed SVG: the instance count once every `use` is
// expanded (counted, never expanded, without recursion), and images embedded in it.

import Foundation
import ImageIO

enum SVGLimits {
    static let maxInstances = 100_000

    /// True when the document is within both limits.
    static func ok(_ root: XMLElement) -> Bool {
        // Every element, and the first element with each id.
        var elements: [XMLElement] = []
        var byID: [String: XMLElement] = [:]
        var stack: [XMLElement] = [root]
        while let e = stack.popLast() {
            elements.append(e)
            // Ids must be unique, and xml:id isn't allowed (renderers differ on both).
            if e.attributes?.contains(where: { ($0.name ?? "") == "xml:id" || ($0.localName == "id" && $0.uri == "http://www.w3.org/XML/1998/namespace") }) == true { return false }
            if let id = e.attribute(forName: "id")?.stringValue {
                guard byID[id] == nil else { return false }
                byID[id] = e
            }
            for case let c as XMLElement in (e.children ?? []).reversed() { stack.append(c) }
        }
        let rules = styleRules(elements, byID)
        return instancesWithinLimit(root, byID: byID, rules: rules) && embeddedImagesWithinLimit(elements)
    }

    /// The `use` target of an element in SVG: `#id` naming an element of the document.
    private static func useTarget(_ e: XMLElement, _ byID: [String: XMLElement]) -> XMLElement? {
        guard (e.localName ?? "") == "use", e.uri == SVG.namespace else { return nil }
        let plain = e.attributes?.first { ($0.localName ?? $0.name) == "href" && ($0.uri ?? "").isEmpty }?.stringValue
        let xlink = e.attributes?.first { ($0.localName ?? "") == "href" && $0.uri == SVG.xlinkNamespace }?.stringValue
        guard let ref = (plain ?? xlink)?.trimmingCharacters(in: .whitespacesAndNewlines), ref.hasPrefix("#") else { return nil }
        return byID[String(ref.dropFirst())]
    }

    /// A `style` element rule that references elements through url(#id) in a counted
    /// property. Selectors other than a single type, class, id or * match everything.
    struct StyleRule {
        enum Selector { case type(String), cls(String), id(String), any }
        var selectors: [Selector]
        var targets: [XMLElement]
        /// Targets given by marker-mid (drawn at every vertex).
        var perVertex: [XMLElement] = []

        func matches(_ e: XMLElement) -> Bool {
            selectors.contains { s in
                switch s {
                case .any: return true
                case .type(let t): return (e.localName ?? "") == t
                case .id(let i): return e.attribute(forName: "id")?.stringValue == i
                case .cls(let c): return (e.attribute(forName: "class")?.stringValue ?? "").split(whereSeparator: { $0.isWhitespace }).contains { $0 == c }
                }
            }
        }
    }

    private static let simpleSelector = try! NSRegularExpression(pattern: #"^(\*|[A-Za-z][\w-]*|\.[\w-]+|#[\w-]+)$"#)

    private static func styleRules(_ elements: [XMLElement], _ byID: [String: XMLElement]) -> [StyleRule] {
        var rules: [StyleRule] = []
        for e in elements where (e.localName ?? "") == "style" {
            var css = e.stringValue ?? ""
            // Drop comments, then read "selectors { declarations }".
            while let a = css.range(of: "/*") {
                if let b = css.range(of: "*/", range: a.upperBound..<css.endIndex) { css.removeSubrange(a.lowerBound..<b.upperBound) } else { css.removeSubrange(a.lowerBound...); break }
            }
            for block in css.split(separator: "}") {
                let parts = block.split(separator: "{", maxSplits: 1)
                guard parts.count == 2 else { continue }
                var targets: [XMLElement] = [], perVertex: [XMLElement] = []
                for decl in parts[1].split(separator: ";") {
                    let kv = decl.split(separator: ":", maxSplits: 1)
                    let prop = kv.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
                    guard kv.count == 2, urlProperties.contains(prop) else { continue }
                    let value = String(kv[1])
                    let range = NSRange(value.startIndex..., in: value)
                    for m in urlRef.matches(in: value, range: range) {
                        guard let r = Range(m.range(at: 1), in: value), let t = byID[String(value[r])] else { continue }
                        if prop == "marker-mid" { perVertex.append(t) } else { targets.append(t) }
                    }
                }
                guard !targets.isEmpty || !perVertex.isEmpty else { continue }
                let selectors: [StyleRule.Selector] = parts[0].split(separator: ",").map { raw in
                    let sel = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard simpleSelector.firstMatch(in: sel, range: NSRange(sel.startIndex..., in: sel)) != nil else { return .any }
                    if sel == "*" { return .any }
                    if sel.hasPrefix(".") { return .cls(String(sel.dropFirst())) }
                    if sel.hasPrefix("#") { return .id(String(sel.dropFirst())) }
                    return .type(sel)
                }
                rules.append(StyleRule(selectors: selectors, targets: targets, perVertex: perVertex))
            }
        }
        return rules
    }

    static let urlProperties: Set<String> = ["fill", "stroke", "clip-path", "mask", "marker-start", "marker-mid", "marker-end"]
    private static let urlRef = try! NSRegularExpression(pattern: #"url\(\s*['"]?#([^'")\s]+)"#, options: .caseInsensitive)

    /// Elements named by url(#id) in the counted properties (attributes or style).
    private static func urlTargets(_ e: XMLElement, _ byID: [String: XMLElement]) -> [XMLElement] {
        var found: [XMLElement] = []
        func scan(_ value: String, property: String) {
            let range = NSRange(value.startIndex..., in: value)
            for m in urlRef.matches(in: value, range: range) {
                guard let r = Range(m.range(at: 1), in: value), let t = byID[String(value[r])] else { continue }
                // marker-mid draws its marker at every vertex.
                let times = property == "marker-mid" ? vertices(e) : 1
                found.append(contentsOf: repeatElement(t, count: min(times, maxInstances + 1)))
            }
        }
        for attr in e.attributes ?? [] {
            let name = (attr.localName ?? attr.name ?? "").lowercased()
            guard let value = attr.stringValue, value.contains("url(") else { continue }
            if urlProperties.contains(name) {
                scan(value, property: name)
            } else if name == "style" {
                // Only declarations of the counted properties.
                for decl in value.split(separator: ";") {
                    let parts = decl.split(separator: ":", maxSplits: 1)
                    let prop = parts.first?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
                    if parts.count == 2, urlProperties.contains(prop) { scan(String(parts[1]), property: prop) }
                }
            }
        }
        return found
    }

    /// Vertices of a path, polyline or polygon: half the numbers in d or points (≥ 1).
    static func vertices(_ e: XMLElement) -> Int {
        guard let text = e.attribute(forName: "d")?.stringValue ?? e.attribute(forName: "points")?.stringValue else { return 1 }
        var numbers = 0, inNumber = false
        for c in text.utf8 {
            let isPart = (c >= 0x30 && c <= 0x39) || c == 0x2E
            if isPart && !inNumber { numbers += 1 }
            inNumber = isPart
        }
        return max(1, numbers / 2)
    }

    /// Instance count of the root (each element 1; a `use` adds its target's count),
    /// with a post-order walk on an explicit stack and one count per element. A cycle
    /// (a `use` reaching itself or an element containing it) fails.
    private static func instancesWithinLimit(_ root: XMLElement, byID: [String: XMLElement], rules: [StyleRule]) -> Bool {
        enum State { case visiting, done(Int) }
        var state: [ObjectIdentifier: State] = [:]
        // Frames: element, and whether its dependencies were pushed.
        var stack: [(XMLElement, Bool)] = [(root, false)]
        func deps(_ e: XMLElement) -> [XMLElement] {
            var d = (e.children ?? []).compactMap { $0 as? XMLElement }
            if let t = useTarget(e, byID) { d.append(t) }
            d += urlTargets(e, byID)
            for r in rules where r.matches(e) {
                d += r.targets
                for t in r.perVertex { d.append(contentsOf: repeatElement(t, count: min(vertices(e), maxInstances + 1))) }
            }
            return d
        }
        while let (e, expanded) = stack.popLast() {
            let key = ObjectIdentifier(e)
            if expanded {
                var total = 1
                for d in deps(e) {
                    guard case .done(let n)? = state[ObjectIdentifier(d)] else { return false }
                    total += n
                    if total > maxInstances { return false }
                }
                state[key] = .done(total)
                continue
            }
            switch state[key] {
            case .done?: continue
            case .visiting?: return false // reached again while its own count is open: a cycle
            case nil: break
            }
            state[key] = .visiting
            stack.append((e, true))
            for d in deps(e) {
                switch state[ObjectIdentifier(d)] {
                case .done?: continue
                case .visiting?: return false
                case nil: stack.append((d, false))
                }
            }
        }
        if case .done(let n)? = state[ObjectIdentifier(root)] { return n <= maxInstances }
        return false
    }

    /// Embedded data: JPEG or PNG images within the per-image limits, and 400 MP together.
    private static func embeddedImagesWithinLimit(_ elements: [XMLElement]) -> Bool {
        var sum = 0.0
        // Every element named image, in any namespace, and both of its hrefs (renderers
        // differ on which they use).
        for e in elements where (e.localName ?? "") == "image" {
          let plain = e.attributes?.first { ($0.localName ?? $0.name) == "href" && ($0.uri ?? "").isEmpty }?.stringValue
          let xlink = e.attributes?.first { ($0.localName ?? "") == "href" && $0.uri == SVG.xlinkNamespace }?.stringValue
          for candidate in [plain, xlink].compactMap({ $0 }) {
            let href = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard href.lowercased().hasPrefix("data:"), let comma = href.firstIndex(of: ","),
                  href[..<comma].lowercased().contains(";base64") else { continue }
            let payload = href[href.index(after: comma)...].filter { !$0.isWhitespace }
            guard let bytes = Data(base64Encoded: String(payload)), let (w, h) = Inspector.pixelSize(of: bytes) else { continue }
            if w > Double(ArtworkLimits.maxPixels) || h > Double(ArtworkLimits.maxPixels) || w * h > ArtworkLimits.maxArea { return false }
            sum += w * h
            if sum > ArtworkLimits.maxArea { return false }
          }
        }
        return true
    }
}
