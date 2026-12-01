// Crop marks (spec/SPEC.md §8). Pure Swift, no AppKit.

import Foundation

/// Crop-mark segments per sheet: [x1, y1, x2, y2] in mm.
struct MarksOutput: Codable, Equatable {
    var sheets: [[[Double]]]
}

enum MarksEngine {
    /// Boxes are expanded by this much before clipping (§8).
    static let clipPad = 0.4
    /// Segments shorter than this are dropped (§8).
    static let minLength = 0.8

    struct Segment: Equatable {
        var x1, y1, x2, y2: Double
    }

    private struct Rect {
        var l, t, r, b: Double
        func expanded(_ d: Double) -> Rect { Rect(l: l - d, t: t - d, r: r + d, b: b + d) }
        func contains(_ x: Double, _ y: Double) -> Bool {
            x >= l - layoutEpsilon && x <= r + layoutEpsilon && y >= t - layoutEpsilon && y <= b + layoutEpsilon
        }
    }

    private static func artworkBox(_ i: Layout.Item) -> Rect {
        Rect(l: i.x - i.bleed, t: i.y - i.bleedV, r: i.x + i.w + i.bleed, b: i.y + i.h + i.bleedV)
    }

    /// Fraction t in [0, 1] along P→P+d where the segment first enters `rect`, or nil.
    private static func entry(_ px: Double, _ py: Double, _ dx: Double, _ dy: Double, _ rect: Rect) -> Double? {
        var t0 = 0.0, t1 = 1.0
        for (p, d, lo, hi) in [(px, dx, rect.l, rect.r), (py, dy, rect.t, rect.b)] {
            if abs(d) < 1e-12 {
                if p < lo - layoutEpsilon || p > hi + layoutEpsilon { return nil }
            } else {
                let a = (lo - p) / d, b = (hi - p) / d
                t0 = max(t0, min(a, b))
                t1 = min(t1, max(a, b))
            }
        }
        return t0 <= t1 + layoutEpsilon ? t0 : nil
    }

    /// Clipping steps 1–3. Nil when the segment is dropped.
    private static func clip(_ s: Segment, against boxes: [Rect], width: Double, height: Double) -> Segment? {
        let dx = s.x2 - s.x1, dy = s.y2 - s.y1
        var t = 1.0
        for box in boxes {
            let r = box.expanded(clipPad)
            if r.contains(s.x1, s.y1) { return nil }
            if let e = entry(s.x1, s.y1, dx, dy, r), e < t { t = e }
        }
        guard Rect(l: 0, t: 0, r: width, b: height).contains(s.x1, s.y1) else { return nil }
        if dx > 0 { t = min(t, (width - s.x1) / dx) } else if dx < 0 { t = min(t, -s.x1 / dx) }
        if dy > 0 { t = min(t, (height - s.y1) / dy) } else if dy < 0 { t = min(t, -s.y1 / dy) }
        let out = Segment(x1: s.x1, y1: s.y1, x2: s.x1 + dx * t, y2: s.y1 + dy * t)
        if hypot(out.x2 - out.x1, out.y2 - out.y1) < minLength - layoutEpsilon { return nil }
        return out
    }

    /// The `marks` operation: crop-mark segments per sheet.
    static func marks(_ project: Project, layout: Layout) -> MarksOutput {
        let geometry = SheetGeometry(project)
        let outer = project.marks.outer, inner = project.marks.inner
        var result: [[[Double]]] = []

        for sheet in layout.sheets {
            let items = sheet.items
            let boxes = items.map(artworkBox)
            var segments: [Segment] = []
            func add(_ s: Segment, _ clipBoxes: [Rect]) {
                if let c = clip(s, against: clipBoxes, width: geometry.width, height: geometry.height) { segments.append(c) }
            }

            if outer.enabled && outer.style == .item {
                let o = outer.offset, l = outer.length
                for (index, item) in items.enumerated() {
                    let others = boxes.enumerated().filter { $0.offset != index }.map { $0.element }
                    let dh = item.bleed + o, dv = item.bleedV + o
                    let (left, top, right, bottom) = (item.x, item.y, item.x + item.w, item.y + item.h)
                    for (cx, cy, sx, sy) in [(left, top, -1.0, -1.0), (left, bottom, -1, 1), (right, top, 1, -1), (right, bottom, 1, 1)] {
                        add(Segment(x1: cx + sx * dh, y1: cy, x2: cx + sx * (dh + l), y2: cy), others)
                        add(Segment(x1: cx, y1: cy + sy * dv, x2: cx, y2: cy + sy * (dv + l)), others)
                    }
                }
            }

            if outer.enabled && outer.style == .edge && !items.isEmpty {
                let o = outer.offset, l = outer.length
                let gl = boxes.map { $0.l }.min()!, gt = boxes.map { $0.t }.min()!
                let gr = boxes.map { $0.r }.max()!, gb = boxes.map { $0.b }.max()!
                func distinct(_ values: [Double]) -> [Double] {
                    var seen = Set<Double>()
                    return values.filter { seen.insert(roundMM($0)).inserted }
                }
                // Outside the bounding box: these skip clipping step 1.
                for x in distinct(items.flatMap { [$0.x, $0.x + $0.w] }) {
                    add(Segment(x1: x, y1: gt - o, x2: x, y2: gt - o - l), [])
                    add(Segment(x1: x, y1: gb + o, x2: x, y2: gb + o + l), [])
                }
                for y in distinct(items.flatMap { [$0.y, $0.y + $0.h] }) {
                    add(Segment(x1: gl - o, y1: y, x2: gl - o - l, y2: y), [])
                    add(Segment(x1: gr + o, y1: y, x2: gr + o + l, y2: y), [])
                }
            }

            if inner.enabled {
                let a = inner.size / 2
                for item in items {
                    for (cx, cy) in [(item.x, item.y), (item.x, item.y + item.h), (item.x + item.w, item.y), (item.x + item.w, item.y + item.h)] {
                        add(Segment(x1: cx, y1: cy, x2: cx + a, y2: cy), [])
                        add(Segment(x1: cx, y1: cy, x2: cx - a, y2: cy), [])
                        add(Segment(x1: cx, y1: cy, x2: cx, y2: cy + a), [])
                        add(Segment(x1: cx, y1: cy, x2: cx, y2: cy - a), [])
                    }
                }
            }

            // Step 4: exact duplicates after rounding to 0.01 mm.
            var seen = Set<[Int]>()
            var unique: [[Double]] = []
            for s in segments {
                let values = [s.x1, s.y1, s.x2, s.y2]
                if seen.insert(values.map { Int(($0 * 100).rounded()) }).inserted { unique.append(values.map(roundMM)) }
            }
            result.append(unique)
        }
        return MarksOutput(sheets: result)
    }
}
