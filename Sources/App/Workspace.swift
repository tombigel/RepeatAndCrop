// Per-window state that isn't part of the document: artwork bytes and inspect
// results (cached), the preview PDF, the selection and the messages.

import AppKit
import ImageIO
import Foundation
import Observation

/// Marks for the preview: segments per sheet, colours per sheet for `auto`.
struct PreviewMarks {
    var segments: [[[Double]]]
    var colors: [[CGColor]?]
    var style: Project.Marks
}

/// One message for the notifications and the Messages list.
struct Message: Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String
    var artwork: String?
}

@MainActor
@Observable
final class Workspace {
    /// The document's file, to find artwork stored by path next to it.
    var fileURL: URL?
    /// The package's entries (embedded artwork by path).
    @ObservationIgnored var archive: [String: Data] = [:]
    /// Selected artwork id; nil shows project info in the inspector.
    var selection: String?
    /// The sheet shown.
    var sheetIndex = 0
    /// The preview: one picture per sheet, drawn straight from the artwork (no PDF).
    private(set) var previewSheets: [Int: CGImage] = [:]
    /// The preview's marks, drawn on screen over it (so thin marks stay visible).
    private(set) var previewMarks: PreviewMarks?
    /// Zoom of the sheet: 1 fits the window.
    var zoom: Double = min(8, max(0.25, ProcessInfo.processInfo.environment["REPEATCROP_ZOOM"].flatMap(Double.init) ?? 1)) // for screenshots
    static let zoomRange = 0.25...8.0
    /// The pointer tool: select and move items, or drag the zoomed sheet around.
    enum Tool { case select, hand }
    var tool: Tool = .select
    /// Number of sheets in the current layout (for Next Sheet).
    var sheetCount = 1
    /// The item last clicked or focused (sheet, index), for Move Selected Item.
    var selectedItem: (sheet: Int, index: Int)?
    /// A move asked for by the menu; the sheet view performs it.
    var pendingNudge: CGSize?
    /// The Sheet popover should open with the custom size fields.
    var openCustomSize = false
    /// The sheet item with keyboard focus ("item-sheet-index"), to scroll it into view.
    var focusedItem: String?
    /// A page group just added, to show once it has sheets.
    var wantedGroup: Int?
    /// The zoomed sheet's scroll view, for the hand tool.
    @ObservationIgnored weak var scrollView: NSScrollView?

    /// Scrolls the zoomed sheet by a drag of `delta` points (content follows the hand).
    func pan(by delta: CGSize) {
        guard let sv = scrollView, let doc = sv.documentView else { return }
        let clip = sv.contentView
        var o = clip.bounds.origin
        o.x -= delta.width
        o.y += clip.isFlipped ? -delta.height : delta.height
        o.x = min(max(0, o.x), max(0, doc.frame.width - clip.bounds.width))
        o.y = min(max(0, o.y), max(0, doc.frame.height - clip.bounds.height))
        clip.scroll(to: o)
        sv.reflectScrolledClipView(clip)
    }

    /// Points per mm at zoom 1 (set by the sheet view from the window size).
    var fitScale: Double = 1

    /// The sheet's size on screen against its real size, in percent.
    var zoomPercent: Int { Int((fitScale * zoom / Self.screenPointsPerMM() * 100).rounded()) }

    /// Points per real millimetre on the screen showing the front window: its size in
    /// points over its physical width (from the display's EDID). Falls back to 72 per inch.
    static func screenPointsPerMM() -> Double {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        if let screen, let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let mm = CGDisplayScreenSize(CGDirectDisplayID(n.uint32Value)).width
            if mm > 50 { return screen.frame.width / mm }
        }
        return 72 / 25.4
    }

    func setZoom(_ z: Double) {
        let c = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, z))
        zoom = abs(c - 1) < 0.01 ? 1 : c
    }

    /// Zooms so the sheet shows at `percent` of its real size (within the zoom range).
    func setZoomPercent(_ percent: Double) {
        guard fitScale > 0 else { return }
        setZoom(percent / 100 * Self.screenPointsPerMM() / fitScale)
    }
    /// Messages dismissed from the floating notifications (still in the Messages list).
    var dismissed: Set<String> = []

    @ObservationIgnored private var dataCache: [String: (key: String, data: Data?)] = [:]
    @ObservationIgnored private var edgeCache: [String: (key: String, color: String?)] = [:]
    @ObservationIgnored private var thumbCache: [String: (key: String, image: CGImage?)] = [:]

    /// A small picture of the artwork for lists.
    /// Made in the background (decoding or drawing a file can be slow); nil until ready.
    func thumbnail(_ art: Project.Artwork) -> CGImage? {
        _ = thumbsVersion // views redraw when a thumbnail arrives
        let k = Self.key(art)
        if let hit = thumbCache[art.id], hit.key == k { return hit.image }
        guard !pending.contains("t" + art.id + k), let (data, page) = picture(art) else { return nil }
        pending.insert("t" + art.id + k)
        let id = art.id
        Task.detached(priority: .utility) {
            let image = EdgeColor.thumbnail(data: data, page: page)
            await MainActor.run {
                self.thumbCache[id] = (k, image)
                self.pending.remove("t" + id + k)
                self.thumbsVersion += 1
            }
        }
        return nil
    }

    /// Bumped when a thumbnail or an edge colour arrives from the background.
    private(set) var thumbsVersion = 0
    private(set) var edgesVersion = 0
    @ObservationIgnored private var pending: Set<String> = []
    /// The user removed an automatic background in this window: don't set it again.
    var autoBackgroundDeclined = false
    /// The colour the app last set automatically, to offer removing it.
    var autoBackground: String?

    init(fileURL: URL?) { self.fileURL = fileURL }

    private static func key(_ art: Project.Artwork) -> String {
        if let d = art.source.data { return "d\(d.utf8.count):\(d.prefix(64)):\(d.suffix(64))" }
        return "p\(art.source.path ?? ""):\(art.source.page ?? 1)"
    }

    /// The artwork's bytes, or nil when they can't be read.
    func data(_ art: Project.Artwork) -> Data? {
        let k = Self.key(art)
        if let hit = dataCache[art.id], hit.key == k { return hit.data }
        let d = ArtworkLoader.data(for: art, projectFolder: fileURL?.deletingLastPathComponent(), explicit: [:], archive: archive)
        dataCache[art.id] = (k, d)
        return d
    }

    /// The inspect result, from the artwork check: nil while the check runs, and when the
    /// artwork can't be used.
    func info(_ art: Project.Artwork) -> ArtworkInfo? {
        guard var i = check(art)?.info else { return nil }
        i.id = art.id
        return i
    }

    // MARK: Artwork checks

    /// Bumped when an artwork check finishes.
    private(set) var checksVersion = 0
    @ObservationIgnored private var checkCache: [String: (key: String, outcome: ArtworkCheck.Outcome)] = [:]

    /// The artwork's check (ArtworkCheck: read and test-drawn in a helper process, within
    /// a time and memory budget). Nil while it runs; started on first use.
    func check(_ art: Project.Artwork) -> ArtworkCheck.Outcome? {
        _ = checksVersion
        let k = Self.key(art)
        if let hit = checkCache[art.id], hit.key == k { return hit.outcome }
        guard let data = data(art) else { return ArtworkCheck.Outcome(failure: .unreadable) }
        guard !pending.contains("c" + art.id + k) else { return nil }
        pending.insert("c" + art.id + k)
        let id = art.id, page = art.source.page ?? 1
        Task {
            let outcome = await ArtworkCheck.run(data, page: page)
            self.checkCache[id] = (k, outcome)
            self.pending.remove("c" + id + k)
            self.checksVersion += 1
        }
        return nil
    }

    /// True while the artwork's check runs.
    func isChecking(_ art: Project.Artwork) -> Bool {
        let k = Self.key(art)
        return pending.contains("c" + art.id + k) && checkCache[art.id]?.key != k
    }

    /// True while any of the project's artwork is being checked.
    func isChecking(_ project: Project) -> Bool {
        _ = checksVersion
        // Every check is asked for (and so started), not just the first one still running.
        return project.artwork.map(check).contains { $0 == nil }
    }

    /// Why the artwork can't be used, when its check refused it.
    func failure(_ art: Project.Artwork) -> ArtworkCheck.Failure? { check(art)?.failure }

    /// A picture of the artwork that is cheap and safe to draw here: the checked preview
    /// copy, or a small JPEG/PNG as it is (with the page to use).
    func picture(_ art: Project.Artwork) -> (Data, Int)? {
        guard let c = check(art), c.failure == nil else { return nil }
        if let proxy = c.proxy { return (proxy, 1) }
        guard c.info?.kind == .raster, let d = data(art) else { return nil }
        return (d, 1)
    }

    /// Runs `then` once every artwork in `project` is checked (with a progress bar meanwhile).
    func whenChecked(_ project: Project, then: @escaping () -> Void) {
        guard isChecking(project) else { then(); return }
        busy = Busy(title: "Reading artwork…", progress: 0)
        AccessibilityNotification.Announcement("Reading artwork").post()
        let flag = CancelFlag()
        busyFlag = flag
        Task { [weak self] in
            while let self, self.busyFlag === flag, self.isChecking(project) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self, self.busyFlag === flag else { return }
            self.busy = nil
            self.busyFlag = nil
            then()
        }
    }

    /// The artwork's solid edge colour, worked out in the background. `ready` is false
    /// while it is still being worked out.
    func edgeColor(_ art: Project.Artwork) -> (ready: Bool, color: String?) {
        let k = Self.key(art)
        if let hit = edgeCache[art.id], hit.key == k { return (true, hit.color) }
        guard check(art) != nil else { return (false, nil) } // asked again when the check finishes
        guard let (data, page) = picture(art) else { return (true, nil) }
        if !pending.contains("e" + art.id + k) {
            pending.insert("e" + art.id + k)
            let id = art.id
            Task.detached(priority: .utility) {
                let c = EdgeColor.of(data: data, page: page)
                await MainActor.run {
                    self.edgeCache[id] = (k, c)
                    self.pending.remove("e" + id + k)
                    self.edgesVersion += 1
                }
            }
        }
        return (false, nil)
    }

    /// The one edge colour every artwork shares, or nil.
    func sharedEdgeColor(_ project: Project) -> String? {
        guard !project.artwork.isEmpty else { return nil }
        let results = project.artwork.map(edgeColor)
        guard results.allSatisfy(\.ready) else { return nil } // asked again when they arrive
        let colors = results.map(\.color)
        guard let first = colors.first ?? nil, colors.allSatisfy({ $0.map { EdgeColor.same($0, first) } ?? false }) else { return nil }
        return EdgeColor.isWhite(first) ? nil : first
    }

    func infos(_ project: Project) -> [ArtworkInfo] { project.artwork.compactMap(info) }

    /// What Print and Export draw: the originals, with each SVG replaced by the PDF its
    /// check drew (so the SVG renderer never runs in the app). Artwork not checked yet, or
    /// refused, is left out.
    func sources(_ project: Project) -> [String: Data] {
        var out: [String: Data] = [:]
        for art in project.artwork {
            guard let c = check(art), c.failure == nil else { continue }
            if let pdf = c.pdf { out[art.id] = pdf } else if let d = data(art) { out[art.id] = d }
        }
        return out
    }

    /// What the preview draws: the checked preview copies, except vector artwork quick to
    /// draw, which is placed as vectors (sharp at any zoom).
    func previewSources(_ project: Project) -> [String: Data] {
        var out = sources(project)
        for art in project.artwork where out[art.id] != nil {
            guard let c = check(art), let proxy = c.proxy else { continue }
            if c.info?.kind == .raster || c.drawMS > ArtworkCheck.vectorPreviewMS { out[art.id] = proxy }
        }
        return out
    }

    /// Cheap pictures for sampling `auto` mark colours: every preview copy.
    func sampleSources(_ project: Project) -> [String: Data] {
        var out: [String: Data] = [:]
        for art in project.artwork { if let c = check(art), c.failure == nil, let proxy = c.proxy { out[art.id] = proxy } }
        return out
    }

    /// Layout and marks for the project (the core is fast; no caching needed).
    func compute(_ project: Project) -> (Layout, MarksOutput) {
        let layout = LayoutEngine.layout(project, infos: infos(project))
        return (layout, MarksEngine.marks(project, layout: layout))
    }

    /// The print-ready PDF.
    func render(_ project: Project) -> PDFRenderer.Result {
        let (layout, marks) = compute(project)
        return PDFRenderer.render(project, layout: layout, marks: marks, sources: sources(project), samples: sampleSources(project))
    }

    /// Renders the preview off the main thread.
    /// Pixels per mm for the preview pictures: the sheet's size on screen (zoom and
    /// Retina) in steps of 1.5×, so zooming re-draws only now and then, and at most about
    /// 30 million pixels per sheet.
    func previewDensity(for project: Project) -> Double {
        let sheet = SheetGeometry(project)
        let backing = NSScreen.main?.backingScaleFactor ?? 2
        let wanted = max(1, fitScale * zoom * backing)
        let step = pow(1.5, (log(wanted) / log(1.5)).rounded(.up))
        let cap = (30_000_000 / max(1, sheet.width * sheet.height)).squareRoot()
        return min(step, cap)
    }

    func refreshPreview(_ project: Project, density: Double) async {
        let (layout, marks) = compute(project)
        // Screen-sized copies made by the artwork checks: the preview doesn't decode
        // full-size photos or heavy drawings on every change. Print and Export use the originals.
        let preview = previewSources(project)
        // Only the sheet shown and its neighbours are drawn (memory doesn't grow with the
        // number of sheets); moving to another sheet draws it then.
        let shown = min(sheetIndex, max(0, layout.sheets.count - 1))
        let wanted: Set<Int> = [shown - 1, shown, shown + 1]
        let result = await Task.detached(priority: .userInitiated) {
            PDFRenderer.renderBitmaps(project, layout: layout, marks: marks, sources: preview,
                                      pixelsPerMM: density, only: wanted, isCancelled: { Task.isCancelled })
        }.value
        guard !Task.isCancelled else { return }
        previewSheets = result.sheets
        previewMarks = PreviewMarks(segments: marks.sheets, colors: result.markColors, style: project.marks)
        if sheetIndex >= layout.sheets.count { sheetIndex = max(0, layout.sheets.count - 1) }
    }

    // MARK: Print PDF, built ahead

    /// The full-quality print PDF for `printProject`, built in the background when the
    /// job has been still for a moment, so Print and PDF export can start at once.
    @ObservationIgnored private var printPDF: Data?
    @ObservationIgnored private var printProject: Project?

    /// What the window is busy preparing (shown as a floating progress bar).
    struct Busy: Equatable {
        var title: String
        var progress: Double
    }
    var busy: Busy?

    /// The print PDF if it is ready for exactly this project.
    func readyPrintPDF(for project: Project) -> Data? {
        project == printProject ? printPDF : nil
    }

    /// Builds the print PDF quietly (lower priority); called after the job is still.
    func prebuildPrintPDF(_ project: Project) async {
        guard readyPrintPDF(for: project) == nil, !project.artwork.isEmpty, !isChecking(project) else { return }
        let (layout, marks) = compute(project)
        let sources = sources(project), samples = sampleSources(project)
        let pdf = await Task.detached(priority: .utility) {
            PDFRenderer.render(project, layout: layout, marks: marks, sources: sources, samples: samples, isCancelled: { Task.isCancelled }).pdf
        }.value
        guard !Task.isCancelled, !pdf.isEmpty else { return }
        printPDF = pdf
        printProject = project
    }

    /// Runs `work` off the main thread with a floating progress bar and a Cancel button,
    /// then `done` on the main thread with its result (nil when cancelled or failed).
    func runBusy<T: Sendable>(_ title: String,
                               work: @escaping @Sendable (_ progress: @escaping @Sendable (Double) -> Void, _ cancelled: @escaping @Sendable () -> Bool) throws -> T,
                               done: @escaping (Result<T, Error>?) -> Void) {
        busyFlag?.cancel()
        let flag = CancelFlag()
        busyFlag = flag
        busy = Busy(title: title, progress: 0)
        AccessibilityNotification.Announcement(title).post()
        Task { [weak self] in
            let result: Result<T, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    return .success(try work({ p in Task { @MainActor in if self?.busyFlag === flag { self?.busy?.progress = p } } },
                                             { flag.isCancelled }))
                } catch { return .failure(error) }
            }.value
            guard let self, self.busyFlag === flag else { return }
            self.busy = nil
            self.busyFlag = nil
            if flag.isCancelled { AccessibilityNotification.Announcement("Cancelled").post(); done(nil); return }
            if case .failure(let e) = result, e is CancellationError { done(nil); return }
            if case .failure(let e) = result { AccessibilityNotification.Announcement("Failed: \(e.localizedDescription)").post() }
            done(result)
        }
    }

    func cancelBusy() {
        if busy != nil { AccessibilityNotification.Announcement("Cancelled").post() }
        busyFlag?.cancel()
        busyFlag = nil
        busy = nil
    }

    @ObservationIgnored private var busyFlag: CancelFlag?

    /// Human messages for the layout's warnings (spec §5 codes).
    func messages(_ project: Project, layout: Layout) -> [Message] {
        // low_dpi uses the threshold from Settings instead of the spec's 200.
        // Artwork still being checked: no messages yet.
        let checking = Set(project.artwork.filter(isChecking).map(\.id))
        let skipped = Set(layout.warnings.filter { $0.code != .lowDPI && $0.code != .svgText && $0.code != .svgContentRemoved }.compactMap(\.artwork))
        var warnings = layout.warnings.filter { $0.code != .lowDPI && !checking.contains($0.artwork ?? "") }
        let threshold = AppDefaults.lowDPI
        for art in project.artwork where !skipped.contains(art.id) && !checking.contains(art.id) {
            if let dpi = Resolver.resolve(art, in: project, info: info(art))?.dpi, dpi < threshold {
                warnings.append(.init(code: .lowDPI, artwork: art.id))
            }
        }
        var seen = Set<String>()
        return warnings.map { w in
            let name = project.artwork.first { $0.id == w.artwork }?.name ?? "The artwork"
            let id = "\(w.code.rawValue):\(w.artwork ?? "")"
            switch w.code {
            case .lowDPI:
                let art = project.artwork.first { $0.id == w.artwork }
                let dpi = art.flatMap { Resolver.resolve($0, in: project, info: info($0))?.dpi }
                let what = art.flatMap(info)?.kind == .vector ? "An image in \(name)" : name
                return Message(id: id, title: "\(what) prints at \(dpi.map { "\(Int($0.rounded()))" } ?? "under 200") dpi",
                               detail: "It may look soft; 300 dpi is ideal.", artwork: w.artwork)
            case .loadFailed:
                switch project.artwork.first(where: { $0.id == w.artwork }).flatMap(failure) {
                case .appUpdated?:
                    // One message for all of them (the same id).
                    return Message(id: "app-updated", title: "\(SettingsFile.appName) was updated while open",
                                   detail: "Quit and reopen it to read new artwork. Your projects are safe.", artwork: nil)
                case .tooComplex?, .tooSlow?, .tooLarge?:
                    return Message(id: id, title: "\(name) is too complex to draw",
                                   detail: "It was left out so the app stays responsive. Simplify or flatten it, or export it as a PNG.",
                                   artwork: w.artwork)
                case .crashed?:
                    return Message(id: id, title: "\(name) couldn't be drawn",
                                   detail: "Reading it failed. Replace it with a JPEG, PNG, PDF or SVG file.", artwork: w.artwork)
                default:
                    return Message(id: id, title: "\(name) can't be read", detail: "Replace it with a JPEG, PNG, PDF or SVG file.", artwork: w.artwork)
                }
            case .bleedExceedsSize:
                return Message(id: id, title: "\(name): the bleed is too large", detail: "Nothing is left to cut. Lower the bleed.", artwork: w.artwork)
            case .largerThanPrintable:
                return Message(id: id, title: "\(name) doesn't fit the sheet", detail: "Use a smaller size or a larger sheet.", artwork: w.artwork)
            case .svgText:
                return Message(id: id, title: "\(name) has text", detail: "It prints with the fonts on this Mac. Convert text to outlines to be sure.", artwork: w.artwork)
            case .svgContentRemoved:
                return Message(id: id, title: "\(name) had scripts or links", detail: "They were left out. Check that nothing is missing.", artwork: w.artwork)
            }
        }
        .filter { seen.insert($0.id).inserted }
    }
}

/// A cancel switch the background work checks (detached tasks don't inherit cancellation).
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
}
