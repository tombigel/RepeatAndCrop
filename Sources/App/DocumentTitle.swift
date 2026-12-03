// The top left of the window: the project's name with a pencil to rename it, and its
// save state ("Not saved yet", "Edited", "Saved"), in place of the system title.
// Undo and Redo buttons sit next to it.

import AppKit
import SwiftUI

/// Watches the window's NSDocument (SwiftUI's DocumentGroup keeps one per window).
@MainActor
@Observable
final class DocumentStatus {
    enum State: Equatable { case unsaved, edited, saved }
    private(set) var name = "Untitled"
    private(set) var state: State = .unsaved
    private(set) var canUndo = false
    private(set) var canRedo = false
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var closeObserver: NSObjectProtocol?
    /// The name an untitled project takes from its artwork (ExportName.save): the title
    /// shows it and Save suggests it. Nil keeps "Untitled".
    @ObservationIgnored var suggestedName: String? { didSet { refresh() } }
    /// Whether this window set the document's display name (cleared once it has a file,
    /// so the file's own name shows).
    @ObservationIgnored private var setDisplayName = false

    var document: NSDocument? { window.flatMap { NSDocumentController.shared.document(for: $0) } }

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        // The custom title replaces the system one (the window keeps it for Mission
        // Control, the Window menu and tabs).
        window.titleVisibility = .hidden
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // Stop with the window (otherwise one timer per closed window keeps firing).
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer?.invalidate(); self?.timer = nil
                if let o = self?.closeObserver { NotificationCenter.default.removeObserver(o) }
            }
        }
        refresh()
    }

    func refresh() {
        guard let doc = document else { return }
        if doc.fileURL == nil {
            if let suggestedName, doc.displayName != suggestedName {
                doc.displayName = suggestedName
                setDisplayName = true
            } else if suggestedName == nil, setDisplayName {
                doc.displayName = nil
                setDisplayName = false
            }
        } else if setDisplayName {
            doc.displayName = nil
            setDisplayName = false
        }
        name = doc.displayName.replacingOccurrences(of: ".repeatcrop", with: "")
        if doc.fileURL == nil {
            state = .unsaved
        } else {
            // Changes wait for autosave, which can take a minute: "Edited" until then
            // (saying "Saving…" made a normal wait look stuck).
            state = doc.hasUnautosavedChanges || doc.isDocumentEdited ? .edited : .saved
        }
        canUndo = doc.undoManager?.canUndo ?? false
        canRedo = doc.undoManager?.canRedo ?? false
    }

    func rename() {
        guard let doc = document else { return }
        if doc.fileURL == nil {
            doc.save(nil)       // an untitled project gets its name when first saved
        } else {
            doc.rename(nil)
        }
    }

    func undo() { document?.undoManager?.undo(); refresh() }
    func redo() { document?.undoManager?.redo(); refresh() }
}

struct DocumentTitleView: View {
    let status: DocumentStatus

    var body: some View {
        Button { status.rename() } label: {
            HStack(spacing: 6) {
                Text(status.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(.secondary)
                Text(stateText).font(.system(size: 11)).foregroundStyle(stateColor)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: status.state)
            }
        }
        .buttonStyle(ToolbarTextButtonStyle())
        .toolTip(status.state == .unsaved ? "Save and name the project" : "Rename the project")
        .accessibilityLabel(status.name)
        .accessibilityValue(stateText)
        .accessibilityHint(status.state == .unsaved ? "Saves and names the project" : "Renames the project")
    }

    /// A hint of colour on top of the words: amber until the project has a file, green
    /// once saved, grey while changes wait for autosave. Darker shades in light mode keep the small text readable.
    private var stateColor: Color {
        switch status.state {
        case .unsaved: return .stateUnsaved
        case .edited: return .secondary
        case .saved: return .stateSaved
        }
    }

    private var stateText: String {
        switch status.state {
        case .unsaved: return "Not saved yet"
        case .edited: return "Edited"
        case .saved: return "Saved"
        }
    }
}

/// Hands the hosting window to `DocumentStatus` once it exists.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { Reader(found: found) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Reader: NSView {
        let found: (NSWindow) -> Void
        init(found: @escaping (NSWindow) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [found] in found(window) }
        }
    }
}

extension Color {
    static let stateUnsaved = Color(nsColor: NSColor(name: "stateUnsaved") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 1.0, green: 0.72, blue: 0.40, alpha: 0.9)
                                                           : NSColor(srgbRed: 0.70, green: 0.36, blue: 0.0, alpha: 1)
    })
    static let stateSaved = Color(nsColor: NSColor(name: "stateSaved") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0.47, green: 0.82, blue: 0.60, alpha: 0.9)
                                                           : NSColor(srgbRed: 0.16, green: 0.48, blue: 0.27, alpha: 1)
    })
}
