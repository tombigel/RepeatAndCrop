// SVG entity rules (spec/SPEC.md §9 "SVG artwork" step 1), checked on the raw bytes
// before XMLDocument sees them: libxml2 has its own entity limits, which differ from
// the spec's, so this pass decides. When it accepts a document, XMLDocument expands the
// internal entities (external entities stay off).

import Foundation

enum SVGEntities {
    /// Total characters entity references may expand to.
    static let maxExpansion = 1_000_000
    /// §9 step 1: entity references nested at most this deep.
    static let maxDepth = 64

    private static let predefined: Set<String> = ["amp", "lt", "gt", "quot", "apos"]

    private enum Entity {
        /// Literal value, with character references not yet replaced.
        case `internal`([UInt8])
        case external
    }

    private struct Failed: Error {}

    /// True when the document's entities are allowed. A malformed DTD fails too.
    static func allowed(_ data: Data) -> Bool {
        var scanner = Scanner(bytes: [UInt8](data))
        return (try? scanner.run()) != nil
    }

    private struct Scanner {
        let bytes: [UInt8]
        var i = 0
        var entities: [String: Entity] = [:]
        /// Expanded length of each referenced entity, once known.
        var lengths: [String: Int] = [:]
        /// Entities being expanded (to find loops).
        var open: Set<String> = []
        var total = 0
        var sawDoctype = false

        init(bytes: [UInt8]) {
            self.bytes = bytes
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { i = 3 }
        }

        func at(_ s: String, _ p: Int) -> Bool {
            let u = Array(s.utf8)
            return p + u.count <= bytes.count && bytes[p..<(p + u.count)].elementsEqual(u)
        }

        /// Moves past the next `end` after `p`.
        func skip(past end: String, from p: Int) throws -> Int {
            let u = Array(end.utf8)
            var q = p
            while q + u.count <= bytes.count {
                if bytes[q] == u[0] && bytes[q..<(q + u.count)].elementsEqual(u) { return q + u.count }
                q += 1
            }
            throw Failed()
        }

        static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0A }
        static func isNameStart(_ b: UInt8) -> Bool {
            (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F || b == 0x3A || b >= 0x80
        }
        static func isName(_ b: UInt8) -> Bool {
            isNameStart(b) || (b >= 0x30 && b <= 0x39) || b == 0x2D || b == 0x2E
        }

        func skipSpace(_ p: Int) -> Int {
            var q = p
            while q < bytes.count && Scanner.isSpace(bytes[q]) { q += 1 }
            return q
        }

        /// A name at `p` and the position after it.
        static func name(in b: [UInt8], at p: Int) throws -> (String, Int) {
            guard p < b.count, isNameStart(b[p]) else { throw Failed() }
            var q = p + 1
            while q < b.count && isName(b[q]) { q += 1 }
            return (String(decoding: b[p..<q], as: UTF8.self), q)
        }

        /// A quoted literal at `p`: its contents and the position after the closing quote.
        func literal(at p: Int) throws -> ([UInt8], Int) {
            guard p < bytes.count, bytes[p] == 0x22 || bytes[p] == 0x27 else { throw Failed() }
            let quote = bytes[p]
            var q = p + 1
            while q < bytes.count && bytes[q] != quote { q += 1 }
            guard q < bytes.count else { throw Failed() }
            return (Array(bytes[(p + 1)..<q]), q + 1)
        }

        /// A reference starting at `p` (on `&`): the entity name, or nil for a character
        /// reference, and the position after the `;`.
        static func reference(in b: [UInt8], at p: Int) throws -> (String?, Int) {
            var q = p + 1
            if q < b.count && b[q] == 0x23 { // &#
                q += 1
                let hex = q < b.count && b[q] == 0x78
                if hex { q += 1 }
                let start = q
                while q < b.count && b[q] != 0x3B { q += 1 }
                guard q < b.count, q > start,
                      let v = UInt32(String(decoding: b[start..<q], as: UTF8.self), radix: hex ? 16 : 10),
                      Unicode.Scalar(v) != nil else { throw Failed() }
                return (nil, q + 1)
            }
            let (n, after) = try name(in: b, at: q)
            guard after < b.count, b[after] == 0x3B else { throw Failed() }
            return (n, after + 1)
        }

        mutating func run() throws {
            while i < bytes.count {
                let b = bytes[i]
                if b == 0x3C { // <
                    if at("<!--", i) { i = try skip(past: "-->", from: i + 4) }
                    else if at("<![CDATA[", i) { i = try skip(past: "]]>", from: i + 9) }
                    else if at("<?", i) { i = try skip(past: "?>", from: i + 2) }
                    else if at("<!DOCTYPE", i) {
                        guard !sawDoctype else { throw Failed() }
                        sawDoctype = true
                        try doctype()
                    } else { i += 1 }
                } else if b == 0x26 { // &
                    let (n, after) = try Scanner.reference(in: bytes, at: i)
                    if let n { try countReference(n) }
                    i = after
                } else {
                    i += 1
                }
            }
        }

        /// A reference outside entity values: predefined ones don't count, declared ones
        /// count their expansion, anything else fails.
        mutating func countReference(_ n: String) throws {
            if Scanner.predefined(n) { return }
            total += try length(of: n)
            if total > SVGEntities.maxExpansion { throw Failed() }
        }

        static func predefined(_ n: String) -> Bool { SVGEntities.predefined.contains(n) }

        /// The expanded length of entity `n` in characters.
        mutating func length(of n: String) throws -> Int {
            if let l = lengths[n] { return l }
            guard case .internal(let literal)? = entities[n], !open.contains(n) else { throw Failed() }
            // §9 step 1: references nested more than 64 deep fail (and keep this recursion shallow).
            guard open.count < SVGEntities.maxDepth else { throw Failed() }
            open.insert(n)
            let text = try replacementText(literal)
            guard !text.contains(0x3C) else { throw Failed() } // <
            var count = 0
            var p = 0
            while p < text.count {
                if text[p] == 0x26 {
                    let (ref, after) = try Scanner.reference(in: text, at: p)
                    if let ref, !Scanner.predefined(ref) { count += try length(of: ref) } else { count += 1 }
                    p = after
                } else {
                    if text[p] & 0xC0 != 0x80 { count += 1 } // one per UTF-8 scalar
                    p += 1
                }
                if count > SVGEntities.maxExpansion { throw Failed() }
            }
            open.remove(n)
            lengths[n] = count
            return count
        }

        /// The literal with its character references replaced.
        func replacementText(_ literal: [UInt8]) throws -> [UInt8] {
            var out: [UInt8] = []
            var p = 0
            while p < literal.count {
                if literal[p] == 0x26 && p + 1 < literal.count && literal[p + 1] == 0x23 {
                    let (_, after) = try Scanner.reference(in: literal, at: p)
                    let hex = literal[p + 2] == 0x78
                    let digits = String(decoding: literal[(p + (hex ? 3 : 2))..<(after - 1)], as: UTF8.self)
                    guard let v = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(v) else { throw Failed() }
                    out.append(contentsOf: Array(String(Character(scalar)).utf8))
                    p = after
                } else {
                    out.append(literal[p])
                    p += 1
                }
            }
            return out
        }

        /// `<!DOCTYPE name ExternalID? ('[' subset ']')? >`; the external subset is never read.
        mutating func doctype() throws {
            var p = skipSpace(i + 9)
            (_, p) = try Scanner.name(in: bytes, at: p)
            while true {
                p = skipSpace(p)
                guard p < bytes.count else { throw Failed() }
                if bytes[p] == 0x22 || bytes[p] == 0x27 { (_, p) = try literal(at: p) }
                else if bytes[p] == 0x5B { p = try subset(from: p + 1) } // [
                else if bytes[p] == 0x3E { i = p + 1; return } // >
                else { (_, p) = try Scanner.name(in: bytes, at: p) } // SYSTEM, PUBLIC
            }
        }

        /// The internal subset from `p` up to and past its `]`.
        mutating func subset(from start: Int) throws -> Int {
            var p = start
            while true {
                p = skipSpace(p)
                guard p < bytes.count else { throw Failed() }
                if bytes[p] == 0x5D { return p + 1 } // ]
                if at("<!--", p) { p = try skip(past: "-->", from: p + 4) }
                else if at("<?", p) { p = try skip(past: "?>", from: p + 2) }
                else if at("<!ENTITY", p) { p = try entityDecl(from: p + 8) }
                else if at("<!ATTLIST", p) || at("<!ELEMENT", p) || at("<!NOTATION", p) {
                    p = try declaration(from: p + 2)
                } else { throw Failed() } // a parameter entity reference, or not well-formed
            }
        }

        /// `<!ENTITY name "value">` or an external one; `<!ENTITY %` fails.
        mutating func entityDecl(from start: Int) throws -> Int {
            var p = skipSpace(start)
            guard p > start, p < bytes.count, bytes[p] != 0x25 else { throw Failed() } // %
            let n: String
            (n, p) = try Scanner.name(in: bytes, at: p)
            p = skipSpace(p)
            guard p < bytes.count else { throw Failed() }
            let entity: Entity
            if bytes[p] == 0x22 || bytes[p] == 0x27 {
                let value: [UInt8]
                (value, p) = try literal(at: p)
                guard !value.contains(0x25) else { throw Failed() } // a parameter entity reference
                entity = .internal(value)
            } else {
                entity = .external
            }
            p = try declaration(from: p, isEntity: true)
            // The first declaration binds; predefined names keep their meaning.
            if entities[n] == nil && !Scanner.predefined(n) { entities[n] = entity }
            return p
        }

        /// The rest of a declaration up to and past its `>`. Literals are skipped, except
        /// that references in ATTLIST defaults count like references in the document;
        /// a `%` outside literals is a parameter entity reference and fails.
        mutating func declaration(from start: Int, isEntity: Bool = false) throws -> Int {
            let attlist = !isEntity && at("ATTLIST", start)
            var p = start
            while p < bytes.count {
                let b = bytes[p]
                if b == 0x3E { return p + 1 }
                if b == 0x25 { throw Failed() }
                if b == 0x22 || b == 0x27 {
                    let value: [UInt8]
                    (value, p) = try literal(at: p)
                    if attlist {
                        var q = 0
                        while q < value.count {
                            if value[q] == 0x26 {
                                let (n, after) = try Scanner.reference(in: value, at: q)
                                if let n { try countReference(n) }
                                q = after
                            } else { q += 1 }
                        }
                    }
                } else {
                    p += 1
                }
            }
            throw Failed()
        }
    }
}

/// §13: SVG elements nested at most 1,000 deep, checked on the raw bytes in one pass
/// (no recursion) before the document is parsed. Entities can't add elements: their
/// replacement text may not contain `<` (§9 step 1).
enum SVGDepth {
    static let maxDepth = 1_000
    /// §9 step 8: any single comment, CDATA section, processing instruction or tag.
    static let maxToken = 8_000_000
    /// Each element is at least one instance (§9 step 8), so more start tags than the
    /// instance limit can stop here, before parsing.
    static let maxElements = SVGLimits.maxInstances

    static func withinLimit(_ data: Data) -> Bool { prepared(data) != nil }

    /// The document without its body comments (they don't draw anything, and
    /// Foundation's XML parser gets very slow on long tokens), or nil when elements nest
    /// deeper than the limit, there are more elements than instances allowed, a token is
    /// too long, or the document ends inside a construct (fail closed). One pass, no
    /// recursion.
    static func prepared(_ data: Data) -> Data? {
        let b = [UInt8](data)
        let n = b.count
        var i = 0, depth = 0, elements = 0
        var out = [UInt8]()
        out.reserveCapacity(n)
        var copied = 0 // bytes of b before this index are in out
        func matches(_ u: [UInt8], at p: Int) -> Bool {
            guard p + u.count <= n else { return false }
            for k in 0..<u.count where b[p + k] != u[k] { return false }
            return true
        }
        func starts(_ s: String, at p: Int) -> Bool { matches(Array(s.utf8), at: p) }
        /// Index just past `s` found from `p`, or nil at the end of the document.
        func skip(past s: String, from p: Int) -> Int? {
            let u = Array(s.utf8)
            var q = p
            while q + u.count <= n { if b[q] == u[0] && matches(u, at: q) { return q + u.count }; q += 1 }
            return nil
        }
        /// End of a token that starts at `start`, within the token limit, or nil.
        func token(from start: Int, past s: String, after p: Int) -> Int? {
            guard let end = skip(past: s, from: p), end - start <= maxToken else { return nil }
            return end
        }
        while i < n {
            guard b[i] == 0x3C else { i += 1; continue } // <
            if starts("<!--", at: i) {
                guard let end = token(from: i, past: "-->", after: i + 4) else { return nil }
                out.append(contentsOf: b[copied..<i])
                i = end
                copied = i
                continue
            }
            if starts("<![CDATA[", at: i) {
                guard let end = token(from: i, past: "]]>", after: i + 9) else { return nil }
                i = end; continue
            }
            if starts("<?", at: i) {
                guard let end = token(from: i, past: "?>", after: i + 2) else { return nil }
                i = end; continue
            }
            if starts("<!", at: i) {
                // <!DOCTYPE …> with an optional [internal subset]: quoted literals,
                // comments and processing instructions inside it are skipped as wholes.
                var q = i + 2, bracket = 0
                var closed = false
                while q < n {
                    let c = b[q]
                    if c == 0x22 || c == 0x27 {
                        var r = q + 1
                        while r < n && b[r] != c { r += 1 }
                        guard r < n else { return nil }
                        q = r + 1; continue
                    }
                    if starts("<!--", at: q) {
                        guard let end = token(from: q, past: "-->", after: q + 4) else { return nil }
                        q = end; continue
                    }
                    if starts("<?", at: q) {
                        guard let end = token(from: q, past: "?>", after: q + 2) else { return nil }
                        q = end; continue
                    }
                    if c == 0x5B { bracket += 1 }
                    else if c == 0x5D { bracket -= 1 }
                    else if c == 0x3E && bracket <= 0 { closed = true; break }
                    q += 1
                }
                guard closed else { return nil }
                i = q + 1; continue
            }
            if i + 1 < n && b[i + 1] == 0x2F { // </name>
                depth -= 1
                guard let end = token(from: i, past: ">", after: i + 2) else { return nil }
                i = end; continue
            }
            // A start tag: find its end, minding quoted attribute values.
            var q = i + 1, quote: UInt8 = 0
            while q < n {
                let c = b[q]
                if quote != 0 { if c == quote { quote = 0 } }
                else if c == 0x22 || c == 0x27 { quote = c }
                else if c == 0x3E { break }
                q += 1
            }
            guard q < n, q - i + 1 <= maxToken else { return nil }
            elements += 1
            if elements > maxElements { return nil }
            let selfClosing = b[q - 1] == 0x2F
            if !selfClosing {
                depth += 1
                if depth > maxDepth { return nil }
            } else if depth + 1 > maxDepth {
                return nil
            }
            i = q + 1
        }
        out.append(contentsOf: b[min(copied, n)..<n])
        return Data(out)
    }
}
