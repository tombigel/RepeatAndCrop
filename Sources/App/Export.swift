// Export: a save panel with a format choice. "PDF for print" is the spec's render
// output as is (no resampling). The other formats are made from it here, in the app:
// a smaller PDF with photos scaled down to a chosen resolution, or one image per sheet.

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf, smallPDF, png, jpeg, tiff
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pdf: return "PDF for print"
        case .smallPDF: return "PDF, smaller file"
        case .png: return "PNG images"
        case .jpeg: return "JPEG images"
        case .tiff: return "TIFF images"
        }
    }

    var type: UTType { output.type }

    var output: OutputFormat {
        switch self {
        case .pdf: return .pdf
        case .smallPDF: return .pdfSmall
        case .png: return .png
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        }
    }

    var isImage: Bool { output.isImage }
    var usesResolution: Bool { self != .pdf }

    var note: String {
        switch self {
        case .pdf: return "Full quality: artwork is placed exactly as given, nothing resampled."
        case .smallPDF: return "Photos above the resolution are scaled down and saved as JPEG. Vectors and marks stay sharp."
        case .png, .jpeg, .tiff: return "One image per sheet, numbered when there is more than one."
        }
    }
}

/// The options under the save panel.
@MainActor
@Observable
final class ExportOptions {
    var format: ExportFormat = .pdf
    var dpi: Int = 300
    static let resolutions = [72, 150, 300, 600]
}

private struct ExportAccessory: View {
    @Bindable var options: ExportOptions
    var body: some View {
        Form {
            Picker("Format", selection: $options.format) {
                ForEach(ExportFormat.allCases) { Text($0.title).tag($0) }
            }
            Picker("Resolution", selection: $options.dpi) {
                ForEach(ExportOptions.resolutions, id: \.self) { Text("\($0) dpi").tag($0) }
            }
            .disabled(!options.format.usesResolution)
            Text(options.format.note).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(width: 440)
    }
}

@MainActor
enum Exporter {
    static let formatKey = "exportFormat"
    static let dpiKey = "exportDPI"

    /// Shows the save panel on `window`; writes the chosen format.
    /// `projectName`: the saved project's name (nil when untitled); the suggested name
    /// is that or the artwork's names, then the date (ExportName).
    static func run(project: Project, workspace: Workspace, projectName: String?, window: NSWindow?,
                    failed: @escaping (String) -> Void) {
        let options = ExportOptions()
        let d = UserDefaults.standard
        options.format = d.string(forKey: formatKey).flatMap(ExportFormat.init(rawValue:)) ?? .pdf
        if d.integer(forKey: dpiKey) > 0 { options.dpi = d.integer(forKey: dpiKey) }

        let panel = NSSavePanel()
        panel.title = "Export"
        panel.prompt = "Export"
        let ext = options.format.type.preferredFilenameExtension ?? "pdf"
        let folder = panel.directoryURL
        let base = ExportName.export(projectName: projectName, artworkNames: project.artwork.map(\.name)) { candidate in
            guard let folder else { return false }
            let file = folder.appendingPathComponent(candidate).appendingPathExtension(ext)
            return FileManager.default.fileExists(atPath: file.path)
                || FileManager.default.fileExists(atPath: OutputFormat.numbered(file, 1).path)
        }
        panel.nameFieldStringValue = base + "." + ext
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let accessory = NSHostingView(rootView: ExportAccessory(options: options))
        accessory.frame.size = accessory.fittingSize
        panel.accessoryView = accessory
        panel.allowedContentTypes = [options.format.type]
        // Keep the file's extension in step with the format.
        let observer = FormatObserver(options: options, panel: panel)
        observer.start()

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            observer.stop()
            guard response == .OK, let url = panel.url else { return }
            d.set(options.format.rawValue, forKey: formatKey)
            d.set(options.dpi, forKey: dpiKey)
            let layout = workspace.compute(project).0
            // Images of several sheets go to numbered names the save panel didn't ask
            // about: confirm before replacing any that exist.
            if options.format.isImage && layout.sheets.count > 1 {
                let existing = (1...layout.sheets.count).map { OutputFormat.numbered(url, $0) }
                    .filter { FileManager.default.fileExists(atPath: $0.path) }
                if !existing.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = "Replace \(existing.count) existing \(existing.count == 1 ? "file" : "files")?"
                    alert.informativeText = "One image per sheet is saved as \(OutputFormat.numbered(url, 1).lastPathComponent) and so on. "
                        + existing.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
                        + (existing.count > 3 ? " and others already exist." : " already \(existing.count == 1 ? "exists" : "exist").")
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: "Replace").hasDestructiveAction = true
                    alert.addButton(withTitle: "Cancel")
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                }
            }
            let format = options.format.output, dpi = options.dpi
            // Every artwork checked first (ArtworkCheck), so nothing is left out for being new.
            workspace.whenChecked(project) {
            let (layout, marks) = workspace.compute(project)
            let sources = workspace.sources(project), samples = workspace.sampleSources(project)
            let ready = workspace.readyPrintPDF(for: project)
            workspace.runBusy("Exporting…", work: { progress, cancelled in
                try OutputFormat.write(format, dpi: dpi, project: project, layout: layout, marks: marks, sources: sources,
                                       samples: samples, to: url, printPDF: ready, progress: progress, isCancelled: cancelled)
            }, done: { result in
                switch result {
                case .failure(let e)?: failed(e.localizedDescription)
                case .success(let files)?:
                    let what = files.count == 1 ? files[0].lastPathComponent : "\(files.count) files"
                    AccessibilityNotification.Announcement("Exported \(what)").post()
                case nil: break
                }
            })
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

}

/// Updates the panel's file type when the format changes.
@MainActor
private final class FormatObserver {
    let options: ExportOptions
    weak var panel: NSSavePanel?
    private var running = false

    init(options: ExportOptions, panel: NSSavePanel) {
        self.options = options
        self.panel = panel
    }

    func start() { running = true; watch() }
    func stop() { running = false }

    private func watch() {
        guard running else { return }
        withObservationTracking {
            _ = options.format
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.running, let panel = self.panel else { return }
                panel.allowedContentTypes = [self.options.format.type]
                let ext = self.options.format.type.preferredFilenameExtension ?? "pdf"
                let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
                panel.nameFieldStringValue = base + "." + ext
                self.watch()
            }
        }
    }
}
