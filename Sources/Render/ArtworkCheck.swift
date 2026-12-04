// Artwork is read and test-drawn in a helper process before the app uses it (spec §13:
// untrusted input). The helper is this binary run with a hidden `--check-artwork <page>`;
// it reads the artwork's bytes on stdin and writes what the app needs on stdout:
//   - the inspect result (§5);
//   - a preview copy (JPEG or PNG, at most `proxyLongSide` pixels on its long side);
//   - for SVG, a one-page PDF of the prepared drawing (§9 step 5), drawn once here so the
//     app places vector PDF pages and never runs the SVG renderer itself;
//   - how long one drawing took.
// The app runs it with a time and memory budget (and, where the system allows it, inside
// a sandbox with no network and no file writes). Artwork that is too slow, too large or
// too complex to draw, or that crashes the helper, is refused: the layout reports it as
// `load_failed`. A crafted file can then only cost the helper, never hang the window.

import AppKit
import CoreGraphics
import Foundation
import ImageIO

enum ArtworkCheck {
    // MARK: Budget

    /// Long side of preview copies, in pixels.
    static let proxyLongSide = 1600
    /// Longest the helper may take, in seconds (wall clock).
    /// (The REPEATCROP_CHECK_* variables are for tests and can only lower a budget.)
    static var timeLimit: Double { min(env("REPEATCROP_CHECK_SECONDS") ?? 20, 20) }
    /// Largest memory footprint the helper may reach, in MB.
    static var memoryLimitMB: Double { min(env("REPEATCROP_CHECK_MB") ?? 3000, 3000) }
    /// Longest one drawing of the artwork at preview size may take, in milliseconds.
    static var drawLimitMS: Double { min(env("REPEATCROP_CHECK_DRAW_MS") ?? 3000, 3000) }
    /// PDF: most drawing operators one page may run, counting a form drawn twice twice.
    static let maxPDFOperators = 10_000_000
    /// PDF: deepest nesting of forms.
    static let maxPDFFormDepth = 32
    /// PDF: most image pixels one page may draw, counting an image drawn twice twice.
    static let maxPDFImagePixels = 2_000_000_000.0
    /// Drawings faster than this (ms) are placed as vectors in the preview; slower ones
    /// show their preview copy.
    static let vectorPreviewMS = 25.0

    private static func env(_ name: String) -> Double? {
        ProcessInfo.processInfo.environment[name].flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
    }

    // MARK: Result

    enum Failure: String, Codable {
        /// The app's own file changed since it was opened (an update installed while
        /// it ran), so its helper can't be trusted to start: reopen the app.
        case appUpdated
        /// Not a JPEG, PNG, HEIF, PDF or SVG within the §13 limits.
        case unreadable
        /// A PDF page with too many operators, forms nested too deep, or too many image pixels.
        case tooComplex
        /// The drawing or the helper took too long.
        case tooSlow
        /// The helper needed too much memory.
        case tooLarge
        /// The helper stopped without an answer.
        case crashed
    }

    struct Outcome: Equatable, Sendable {
        var info: ArtworkInfo?
        /// Preview copy (JPEG or PNG), upright. Nil for small JPEG/PNG (the original serves); always set for HEIF.
        var proxy: Data?
        /// SVG only: the drawing as a one-page PDF, to place instead of the SVG.
        var pdf: Data?
        /// One drawing at preview size, in milliseconds.
        var drawMS: Double = 0
        var failure: Failure?
        /// The helper's highest memory footprint in MB, as it reports it.
        var peakMB: Double?
    }

    private struct Header: Codable {
        var info: ArtworkInfo?
        var drawMS: Double
        var failure: Failure?
        var peakMB: Double?
    }

    // MARK: Helper side

    static let helperFlag = "--check-artwork"

    /// The helper's entry point. Returns the exit status.
    static func helperMain(_ args: [String]) -> Int32 {
        // Belt and braces next to the parent's watch: CPU time.
        var cpu = rlimit(rlim_cur: rlim_t(timeLimit + 5), rlim_max: rlim_t(timeLimit + 10))
        setrlimit(RLIMIT_CPU, &cpu)

        let page = args.first.flatMap(Int.init) ?? 1
        let input = FileHandle.standardInput
        var data = Data()
        while let chunk = try? input.read(upToCount: 1 << 20), !chunk.isEmpty {
            data.append(chunk)
            if data.count > ArtworkLimits.maxFileBytes { break }
        }
        let outcome = check(data, page: page)
        // Its own peak footprint: a check faster than the parent's sampling still counts.
        let header = Header(info: outcome.info, drawMS: outcome.drawMS, failure: outcome.failure, peakMB: peakFootprintMB(getpid()))
        guard let frame = encode(header: header, proxy: outcome.proxy, pdf: outcome.pdf) else { return 1 }
        do { try FileHandle.standardOutput.write(contentsOf: frame) } catch { return 1 }
        return 0
    }

    /// The checks themselves (also used directly by the tests).
    static func check(_ data: Data, page: Int) -> Outcome {
        guard data.count <= ArtworkLimits.maxFileBytes, var info = Inspector.inspect(data: data, id: "a", page: page) else {
            return Outcome(failure: .unreadable)
        }
        info.id = ""
        switch Inspector.kind(of: data) {
        case .image:
            let start = Date()
            let proxy = rasterProxy(data)
            return Outcome(info: info, proxy: proxy, drawMS: Date().timeIntervalSince(start) * 1000)
        case .svg:
            guard let doc = SVG.parse(data), let pdf = svgPDF(doc), let (document, p) = pdfPage(pdf, page: 1) else {
                return Outcome(failure: .unreadable)
            }
            return withExtendedLifetime(document) { drawn(p, info: info, pdf: pdf) }
        case .pdf:
            guard let (document, p) = pdfPage(data, page: page) else { return Outcome(failure: .unreadable) }
            return withExtendedLifetime(document) {
                guard isSimpleEnough(p) else { return Outcome(failure: .tooComplex) }
                return drawn(p, info: info, pdf: nil)
            }
        case nil:
            return Outcome(failure: .unreadable)
        }
    }

    /// The page with its document (a page whose document is gone can't be scanned).
    private static func pdfPage(_ data: Data, page: Int) -> (CGPDFDocument, CGPDFPage)? {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              !doc.isEncrypted || doc.isUnlocked, doc.numberOfPages >= 1, doc.numberOfPages <= ArtworkLimits.maxPDFPages,
              page >= 1, page <= doc.numberOfPages, let p = doc.page(at: page) else { return nil }
        return (doc, p)
    }

    /// Draws the page once at preview size, timed; refuses it when that takes too long.
    private static func drawn(_ page: CGPDFPage, info: ArtworkInfo, pdf: Data?) -> Outcome {
        let start = Date()
        guard let image = drawPage(page) else { return Outcome(failure: .unreadable) }
        let ms = Date().timeIntervalSince(start) * 1000
        guard ms <= drawLimitMS else { return Outcome(drawMS: ms, failure: .tooSlow) }
        return Outcome(info: info, proxy: encodeImage(image), pdf: pdf, drawMS: ms)
    }

    /// The prepared SVG drawn into a one-page PDF at its natural size (mm → points).
    static func svgPDF(_ doc: SVG.Document) -> Data? {
        guard let image = NSImage(data: doc.prepared), image.size.width > 0, image.size.height > 0 else { return nil }
        let k = 72 / 25.4
        var box = CGRect(x: 0, y: 0, width: doc.width * k, height: doc.height * k)
        guard box.width > 0, box.height > 0 else { return nil }
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: box)
        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        return out as Data
    }

    /// The page upright (CropBox, /Rotate) on a transparent bitmap, long side `proxyLongSide`.
    private static func drawPage(_ page: CGPDFPage) -> CGImage? {
        var box = page.getBoxRect(.cropBox)
        if box.isEmpty { box = page.getBoxRect(.mediaBox) }
        guard !box.isEmpty else { return nil }
        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        let upright = rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        let s = Double(proxyLongSide) / max(upright.width, upright.height)
        let w = max(1, Int((upright.width * s).rounded())), h = max(1, Int((upright.height * s).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: CGFloat(w) / upright.width, y: CGFloat(h) / upright.height)
        let (cw, ch) = (box.width, box.height)
        switch rotation {
        case 90: ctx.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: cw))
        case 180: ctx.concatenate(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: cw, ty: ch))
        case 270: ctx.concatenate(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: ch, ty: 0))
        default: break
        }
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.clip(to: box)
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    /// JPEG when every pixel is opaque, PNG otherwise.
    private static func encodeImage(_ image: CGImage) -> Data? {
        let alpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) && hasTransparency(image)
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, (alpha ? "public.png" : "public.jpeg") as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// True when any pixel is not fully opaque (many PNGs carry an alpha channel they don't use).
    static func hasTransparency(_ image: CGImage) -> Bool {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { return true }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = raw.assumingMemoryBound(to: UInt8.self)
        var i = 3
        while i < w * h * 4 { if px[i] < 255 { return true }; i += 4 }
        return false
    }

    /// A smaller upright copy of a JPEG or PNG longer than `proxyLongSide`; nil when the
    /// original is small enough to draw as it is. HEIF always gets a copy (JPEG or PNG,
    /// at most `proxyLongSide`), so the app never decodes HEIF itself for the preview.
    static func rasterProxy(_ data: Data) -> Data? {
        guard let format = Inspector.imageFormat(of: data),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, Inspector.imageIndex(src), nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              max(w, h) > proxyLongSide || format == .heif, w <= ArtworkLimits.maxPixels, h <= ArtworkLimits.maxPixels,
              Double(w) * Double(h) <= ArtworkLimits.maxArea else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: proxyLongSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, Inspector.imageIndex(src), options as CFDictionary) else { return nil }
        return encodeImage(image)
    }

    // MARK: PDF complexity

    /// Counts the page's drawing work without drawing it: every operator, with forms
    /// counted once per use (a form drawn twice by a form drawn twice counts four times),
    /// and the pixels of every image use. Refuses deep or circular form nesting.
    static func isSimpleEnough(_ page: CGPDFPage) -> Bool {
        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        let scan = PDFScan()
        let total = scan.cost(of: stream, key: nil)
        return !scan.failed && total.ops <= maxPDFOperators && total.pixels <= maxPDFImagePixels
    }

    // MARK: Framing

    private static let magic = Data("RNC1".utf8)

    private static func encode(header: Header, proxy: Data?, pdf: Data?) -> Data? {
        guard let json = try? JSONEncoder().encode(header) else { return nil }
        var out = magic
        for part in [json, proxy ?? Data(), pdf ?? Data()] {
            var n = UInt32(part.count).bigEndian
            out.append(Data(bytes: &n, count: 4))
            out.append(part)
        }
        return out
    }

    private static func decode(_ data: Data) -> Outcome? {
        guard data.starts(with: magic) else { return nil }
        var parts: [Data] = []
        var i = data.startIndex + magic.count
        for _ in 0..<3 {
            guard data.endIndex - i >= 4 else { return nil }
            let n = data[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            i += 4
            guard n >= 0, data.endIndex - i >= n else { return nil }
            parts.append(Data(data[i..<i + n]))
            i += n
        }
        guard i == data.endIndex, let header = try? JSONDecoder().decode(Header.self, from: parts[0]) else { return nil }
        if let f = header.failure { return Outcome(drawMS: header.drawMS, failure: f, peakMB: header.peakMB) }
        guard let info = header.info else { return nil }
        return Outcome(info: info, proxy: parts[1].isEmpty ? nil : parts[1], pdf: parts[2].isEmpty ? nil : parts[2],
                       drawMS: header.drawMS, failure: nil, peakMB: header.peakMB)
    }

    // MARK: App side

    /// The binary to run as the helper (this app's own; the tests set the CLI build).
    nonisolated(unsafe) static var executable: URL? = Bundle.main.executableURL

    /// The app's file as it was at launch (see `markLaunch`); nil until then.
    nonisolated(unsafe) static var launchIdentity: String?

    /// Called once when the app starts.
    static func markLaunch() { launchIdentity = fileIdentity(Bundle.main.executableURL) }

    /// Which file is at `url` and which version of it: device, inode, size and change time.
    static func fileIdentity(_ url: URL?) -> String? {
        guard let url else { return nil }
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        return "\(s.st_dev):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)"
    }

    /// True when the helper would be a different program from the running app.
    static var appWasReplaced: Bool {
        guard let launch = launchIdentity, executable == Bundle.main.executableURL else { return false }
        return fileIdentity(executable) != launch
    }

    /// At most this many helpers run at once (about one per performance core, 2 to 8).
    /// Waiting for a slot holds no thread: with a blocking semaphore on the shared thread
    /// pool, ~80 artworks at once used up the pool and the running checks' pipes never
    /// got a thread (a deadlock).
    private static let slots = CheckSlots(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))

    /// Checks the artwork in the helper, off the calling thread.
    static func run(_ data: Data, page: Int) async -> Outcome {
        await slots.acquire()
        let outcome = await withCheckedContinuation { done in
            // A thread of its own: runNow blocks while it watches the helper.
            Thread { done.resume(returning: runNow(data, page: page)) }.start()
        }
        await slots.release()
        return outcome
    }

    /// The sandbox profile: nothing over the network, no files written, no other programs.
    private static func profile(for exe: URL) -> String {
        let path = exe.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "(version 1)(allow default)(deny network*)(deny file-write* (require-not (literal \"/dev/null\")))"
            + "(deny process-fork)(deny process-exec (require-not (literal \"\(path)\")))"
    }

    /// Whether `sandbox-exec` works here (it doesn't inside another sandbox).
    private static let sandboxWorks: Bool = {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        p.arguments = ["-p", "(version 1)(allow default)(deny network*)", "/usr/bin/true"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }()

    /// Runs the helper and waits for it (blocking), within the budget.
    static func runNow(_ data: Data, page: Int) -> Outcome {
        guard data.count <= ArtworkLimits.maxFileBytes, let exe = executable else { return Outcome(failure: .unreadable) }
        if appWasReplaced { return Outcome(failure: .appUpdated) }
        signal(SIGPIPE, SIG_IGN)
        let process = Process()
        let args = [helperFlag, String(page)]
        if sandboxWorks {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = ["-p", profile(for: exe), exe.path] + args
        } else {
            process.executableURL = exe
            process.arguments = args
        }
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return Outcome(failure: .crashed) }
        let pid = process.processIdentifier

        // Pipe I/O on threads of their own (never the shared pool, which callers may fill).
        let group = DispatchGroup()
        group.enter()
        Thread {
            try? input.fileHandleForWriting.write(contentsOf: data)
            try? input.fileHandleForWriting.close()
            group.leave()
        }.start()
        let reply = Collector()
        // Most the reply can hold: the preview copy and the SVG's PDF.
        let replyLimit = 64 * 1024 * 1024 + ArtworkLimits.maxSVGBytes * 8
        group.enter()
        Thread {
            let h = output.fileHandleForReading
            while let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty {
                if !reply.append(chunk, limit: replyLimit) { kill(pid, SIGKILL); break }
            }
            group.leave()
        }.start()

        let start = Date()
        var stopped: Failure?
        while process.isRunning {
            usleep(20_000)
            if Date().timeIntervalSince(start) > timeLimit { stopped = .tooSlow; kill(pid, SIGKILL); break }
            if let mb = footprintMB(pid), mb > memoryLimitMB { stopped = .tooLarge; kill(pid, SIGKILL); break }
        }
        process.waitUntilExit()
        group.wait()
        if let stopped { return Outcome(failure: stopped) }
        if process.terminationReason == .uncaughtSignal {
            return Outcome(failure: process.terminationStatus == SIGXCPU ? .tooSlow : .crashed)
        }
        guard process.terminationStatus == 0, let outcome = decode(reply.data) else { return Outcome(failure: .crashed) }
        if let peak = outcome.peakMB, peak > memoryLimitMB { return Outcome(failure: .tooLarge) }
        return outcome
    }

    /// The most memory the process has had so far, in MB.
    private static func peakFootprintMB(_ pid: pid_t) -> Double? { rusage(pid).map { Double($0.ri_lifetime_max_phys_footprint) / 1_048_576 } }

    private static func rusage(_ pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return r == 0 ? info : nil
    }

    /// The process's memory footprint in MB (what Activity Monitor shows as Memory).
    private static func footprintMB(_ pid: pid_t) -> Double? { rusage(pid).map { Double($0.ri_phys_footprint) / 1_048_576 } }
}

/// A counting limit that callers wait on without holding a thread.
private actor CheckSlots {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init(_ count: Int) { free = count }

    func acquire() async {
        if free > 0 { free -= 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}

/// Bytes gathered from another thread.
private final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    var data: Data { lock.lock(); defer { lock.unlock() }; return bytes }
    /// False once the limit is passed.
    func append(_ chunk: Data, limit: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        bytes.append(chunk)
        return bytes.count <= limit
    }
}

/// The PDF operator count (see `ArtworkCheck.isSimpleEnough`).
private final class PDFScan {
    struct Cost { var ops = 0; var pixels = 0.0 }
    /// Cost of each form already counted, by its stream.
    private var forms: [UnsafeRawPointer: Cost] = [:]
    /// Forms being counted now (to refuse circular use).
    private var active: Set<UnsafeRawPointer> = []
    /// The running count of each stream being scanned (innermost last).
    fileprivate var stack: [Cost] = []
    fileprivate var failed = false

    private static let table: CGPDFOperatorTableRef = {
        let t = CGPDFOperatorTableCreate()!
        let counted: CGPDFOperatorCallback = { _, info in
            guard let info else { return }
            let scan = Unmanaged<PDFScan>.fromOpaque(info).takeUnretainedValue()
            scan.add(Cost(ops: 1))
        }
        // Every operator in the PDF reference (ISO 32000-1, Annex A) except Do.
        let names = ["b", "B", "b*", "B*", "BDC", "BI", "BMC", "BT", "BX", "c", "cm", "CS", "cs", "d", "d0", "d1",
                     "EMC", "ET", "EX", "f", "F", "f*", "G", "g", "gs", "h", "i", "j", "J", "K", "k", "l",
                     "m", "M", "MP", "n", "q", "Q", "re", "RG", "rg", "ri", "s", "S", "SC", "sc", "SCN", "scn", "sh",
                     "T*", "Tc", "Td", "TD", "Tf", "TJ", "Tj", "TL", "Tm", "Tr", "Ts", "Tw", "Tz", "v", "w", "W", "W*",
                     "y", "'", "\""]
        for n in names { CGPDFOperatorTableSetCallback(t, n, counted) }
        CGPDFOperatorTableSetCallback(t, "Do") { scanner, info in
            guard let info else { return }
            let scan = Unmanaged<PDFScan>.fromOpaque(info).takeUnretainedValue()
            scan.add(Cost(ops: 1))
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            let cs = CGPDFScannerGetContentStream(scanner)
            guard let object = CGPDFContentStreamGetResource(cs, "XObject", name) else { return }
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let dict = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype else { return }
            switch String(cString: subtype) {
            case "Image":
                var w: CGPDFInteger = 0, h: CGPDFInteger = 0
                _ = CGPDFDictionaryGetInteger(dict, "Width", &w)
                _ = CGPDFDictionaryGetInteger(dict, "Height", &h)
                scan.add(Cost(pixels: Double(max(0, w)) * Double(max(0, h))))
            case "Form":
                let key = unsafeBitCast(stream, to: UnsafeRawPointer.self)
                // The form's own resources (names it doesn't define come from its parent).
                var resources: CGPDFDictionaryRef?
                _ = CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
                let child = CGPDFContentStreamCreateWithStream(stream, resources ?? dict, cs)
                defer { CGPDFContentStreamRelease(child) }
                scan.add(scan.cost(of: child, key: key))
            default:
                break
            }
        }
        return t
    }()

    fileprivate func add(_ c: Cost) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].ops = min(Int.max / 4, stack[stack.count - 1].ops + c.ops)
        stack[stack.count - 1].pixels += c.pixels
        // Already over the limit: stop counting (the scanners finish their current stream).
        if stack[stack.count - 1].ops > ArtworkCheck.maxPDFOperators || stack[stack.count - 1].pixels > ArtworkCheck.maxPDFImagePixels {
            failed = true
        }
    }

    /// Cost of one content stream (a form's is remembered by `key`).
    func cost(of stream: CGPDFContentStreamRef, key: UnsafeRawPointer?) -> Cost {
        if let key, let known = forms[key] { return known }
        if failed { return Cost() }
        if let key {
            guard !active.contains(key), active.count < ArtworkCheck.maxPDFFormDepth else { failed = true; return Cost() }
            active.insert(key)
        }
        stack.append(Cost())
        let scanner = CGPDFScannerCreate(stream, Self.table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        let total = stack.removeLast()
        if let key { active.remove(key); forms[key] = total }
        return total
    }
}
