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
            if let id = e.attribute(forName: "id")?.stringValue, byID[id] == nil { byID[id] = e }
            for case let c as XMLElement in (e.children ?? []).reversed() { stack.append(c) }
        }
        return instancesWithinLimit(root, byID: byID) && embeddedImagesWithinLimit(elements)
    }

    /// The `use` target of an element in SVG: `#id` naming an element of the document.
    private static func useTarget(_ e: XMLElement, _ byID: [String: XMLElement]) -> XMLElement? {
        guard (e.localName ?? "") == "use", e.uri == SVG.namespace else { return nil }
        let plain = e.attributes?.first { ($0.localName ?? $0.name) == "href" && ($0.uri ?? "").isEmpty }?.stringValue
        let xlink = e.attributes?.first { ($0.localName ?? "") == "href" && $0.uri == SVG.xlinkNamespace }?.stringValue
        guard let ref = (plain ?? xlink)?.trimmingCharacters(in: .whitespacesAndNewlines), ref.hasPrefix("#") else { return nil }
        return byID[String(ref.dropFirst())]
    }

    /// Instance count of the root (each element 1; a `use` adds its target's count),
    /// with a post-order walk on an explicit stack and one count per element. A cycle
    /// (a `use` reaching itself or an element containing it) fails.
    private static func instancesWithinLimit(_ root: XMLElement, byID: [String: XMLElement]) -> Bool {
        enum State { case visiting, done(Int) }
        var state: [ObjectIdentifier: State] = [:]
        // Frames: element, and whether its dependencies were pushed.
        var stack: [(XMLElement, Bool)] = [(root, false)]
        func deps(_ e: XMLElement) -> [XMLElement] {
            var d = (e.children ?? []).compactMap { $0 as? XMLElement }
            if let t = useTarget(e, byID) { d.append(t) }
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
        for e in elements where (e.localName ?? "") == "image" && e.uri == SVG.namespace {
            let plain = e.attributes?.first { ($0.localName ?? $0.name) == "href" && ($0.uri ?? "").isEmpty }?.stringValue
            let xlink = e.attributes?.first { ($0.localName ?? "") == "href" && $0.uri == SVG.xlinkNamespace }?.stringValue
            guard let href = (plain ?? xlink)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  href.lowercased().hasPrefix("data:"), let comma = href.firstIndex(of: ","),
                  href[..<comma].lowercased().contains(";base64") else { continue }
            let payload = href[href.index(after: comma)...].filter { !$0.isWhitespace }
            guard let bytes = Data(base64Encoded: String(payload)), let (w, h) = Inspector.pixelSize(of: bytes) else { continue }
            if w > Double(ArtworkLimits.maxPixels) || h > Double(ArtworkLimits.maxPixels) || w * h > ArtworkLimits.maxArea { return false }
            sum += w * h
            if sum > ArtworkLimits.maxArea { return false }
        }
        return true
    }
}
