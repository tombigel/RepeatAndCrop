// Per-window state that isn't part of the document: artwork bytes and inspect
// results (cached), the preview PDF, the selection and the messages.

import AppKit
import Foundation
import Observation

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
    /// Selected artwork id; nil shows project info in the inspector.
    var selection: String?
    /// The sheet shown.
    var sheetIndex = 0
    /// Rendered preview, one PDF page per sheet.
    private(set) var preview: CGPDFDocument?
    /// Messages dismissed from the floating notifications (still in the Messages list).
    var dismissed: Set<String> = []

    @ObservationIgnored private var dataCache: [String: (key: String, data: Data?)] = [:]
    @ObservationIgnored private var infoCache: [String: (key: String, info: ArtworkInfo?)] = [:]

    init(fileURL: URL?) { self.fileURL = fileURL }

    private static func key(_ art: Project.Artwork) -> String {
        if let d = art.source.data { return "d\(d.utf8.count):\(d.prefix(64)):\(d.suffix(64))" }
        return "p\(art.source.path ?? ""):\(art.source.page ?? 1)"
    }

    /// The artwork's bytes, or nil when they can't be read.
    func data(_ art: Project.Artwork) -> Data? {
        let k = Self.key(art)
        if let hit = dataCache[art.id], hit.key == k { return hit.data }
        let d = ArtworkLoader.data(for: art, projectFolder: fileURL?.deletingLastPathComponent(), explicit: [:])
        dataCache[art.id] = (k, d)
        return d
    }

    func info(_ art: Project.Artwork) -> ArtworkInfo? {
        let k = Self.key(art)
        if let hit = infoCache[art.id], hit.key == k { return hit.info }
        let i = data(art).flatMap { Inspector.inspect(data: $0, id: art.id, page: art.source.page ?? 1) }
        infoCache[art.id] = (k, i)
        return i
    }

    func infos(_ project: Project) -> [ArtworkInfo] { project.artwork.compactMap(info) }

    func sources(_ project: Project) -> [String: Data] {
        var out: [String: Data] = [:]
        for art in project.artwork { if let d = data(art) { out[art.id] = d } }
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
        return PDFRenderer.render(project, layout: layout, marks: marks, sources: sources(project))
    }

    /// Renders the preview off the main thread.
    func refreshPreview(_ project: Project) async {
        let (layout, marks) = compute(project)
        let sources = sources(project)
        let pdf = await Task.detached(priority: .userInitiated) {
            PDFRenderer.render(project, layout: layout, marks: marks, sources: sources).pdf
        }.value
        guard !Task.isCancelled, let provider = CGDataProvider(data: pdf as CFData) else { return }
        preview = CGPDFDocument(provider)
        if sheetIndex >= layout.sheets.count { sheetIndex = max(0, layout.sheets.count - 1) }
    }

    /// Human messages for the layout's warnings (spec §5 codes).
    func messages(_ project: Project, layout: Layout) -> [Message] {
        layout.warnings.map { w in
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
                return Message(id: id, title: "\(name) can't be read", detail: "Replace it with a JPEG, PNG, PDF or SVG file.", artwork: w.artwork)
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
    }
}
