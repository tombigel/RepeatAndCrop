// The app: one window per project document, plus Settings. Started from main.swift
// when the binary isn't run as the command line.

import SwiftUI

struct RepeatAndCropApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: ProjectDocument()) { file in
            ProjectWindow(document: file.$document, fileURL: file.fileURL)
        }
        .defaultSize(width: 1200, height: 820)
        .commands {
            ProjectCommands()
            ZoomCommands()
        }

        Settings {
            SettingsView()
        }

        Window("Repeat & Crop Help", id: HelpView.windowID) {
            HelpView()
        }
        .defaultSize(width: 760, height: 560)
    }
}


// MARK: - View ▸ Zoom

struct WorkspaceKey: FocusedValueKey { typealias Value = Workspace }
extension FocusedValues {
    var workspace: Workspace? {
        get { self[WorkspaceKey.self] }
        set { self[WorkspaceKey.self] = newValue }
    }
}

/// View ▸ Zoom In (⌘+), Zoom Out (⌘−), Zoom to Fit (⌘0) for the front window's sheet.
struct ZoomCommands: Commands {
    @FocusedValue(\.workspace) private var workspace

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            Button("Zoom In") { set(workspace.map { $0.zoom * 1.25 }) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(workspace == nil || (workspace?.zoom ?? 1) >= Workspace.zoomRange.upperBound)
            Button("Zoom Out") { set(workspace.map { $0.zoom / 1.25 }) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(workspace == nil || (workspace?.zoom ?? 1) <= Workspace.zoomRange.lowerBound)
            Button("Zoom to Fit") { set(1) }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(workspace == nil || (workspace?.zoom ?? 1) == 1)
            Divider()
        }
    }

    private func set(_ z: Double?) {
        guard let workspace, let z else { return }
        workspace.setZoom(z)
    }
}

// MARK: - App menus

/// What the front project window can do, for the menus.
struct WindowActions {
    var project: Binding<Project>
    /// The whole project and the page group shown, for the Pages items.
    var whole: Binding<Project>
    var group: Int?
    var addSize: () -> Void
    var perArtwork: () -> Void
    var addArtwork: () -> Void
    var export: () -> Void
    var print: () -> Void
    var open: (BarItem) -> Void
    var toggleInspector: () -> Void
    var inspectorShown: Bool
    var toggleArtworkList: () -> Void
}

struct WindowActionsKey: FocusedValueKey { typealias Value = WindowActions }
extension FocusedValues {
    var windowActions: WindowActions? {
        get { self[WindowActionsKey.self] }
        set { self[WindowActionsKey.self] = newValue }
    }
}

/// File (Add Artwork, Export, Print), View (inspector, artwork list, units), a Layout
/// menu with the bottom bar's settings and common switches, and Help.
struct ProjectCommands: Commands {
    @FocusedValue(\.windowActions) private var actions
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Units.storageKey) private var unit = LengthUnit.regionDefault.rawValue

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Tab") { TabRequest.newTab() }
                .keyboardShortcut("t")
            Button("Open in New Tab…") { TabRequest.openInNewTab() }
                .keyboardShortcut("o", modifiers: [.command, .option])
            Divider()
            Button("Add Artwork…") { actions?.addArtwork() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("Export…") { actions?.export() }
                .keyboardShortcut("e")
                .disabled(isEmpty)
            Button("Print…") { actions?.print() }
                .keyboardShortcut("p")
                .disabled(isEmpty)
        }

        CommandGroup(after: .sidebar) {
            Button(actions?.inspectorShown == false ? "Show Inspector" : "Hide Inspector") { actions?.toggleInspector() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(actions == nil)
            Button("Artwork List") { actions?.toggleArtworkList() }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(actions == nil)
            Divider()
            Picker("Units", selection: $unit) {
                ForEach(LengthUnit.allCases) { Text($0.label).tag($0.rawValue) }
            }
            Button("Switch Units") {
                let all = LengthUnit.allCases
                let now = LengthUnit(rawValue: unit) ?? .regionDefault
                unit = all[(all.firstIndex(of: now)! + 1) % all.count].rawValue
            }
            .keyboardShortcut("u", modifiers: [.command, .control])
        }

        CommandMenu("Layout") {
            Button("Sheet…") { actions?.open(.sheet) }.keyboardShortcut("1")
            Button("Size and Copies…") { actions?.open(.size) }.keyboardShortcut("2")
            Button("Bleed and Spacing…") { actions?.open(.spacing) }.keyboardShortcut("3")
            Button("Crop Marks…") { actions?.open(.marks) }.keyboardShortcut("4")
            Divider()
            if let p = actions?.project {
                Toggle("Landscape", isOn: Binding(get: { p.wrappedValue.sheet.orientation == .landscape },
                                                  set: { p.wrappedValue.sheet.orientation = $0 ? .landscape : .portrait }))
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Picker("Copies", selection: p.copies.mode) {
                    Text("Auto").tag(Project.CopiesMode.auto)
                    Text("Fill the Sheet").tag(Project.CopiesMode.fill)
                    Text("Exact Number").tag(Project.CopiesMode.exact)
                }
                Picker("Crop Marks", selection: Binding(get: { MarksPreset.of(p.wrappedValue.marks) },
                                                        set: { $0.apply(to: &p.wrappedValue.marks) })) {
                    ForEach(MarksPreset.allCases.filter { $0 != .custom }) { Text($0.menuLabel).tag($0) }
                }
                Divider()
                Toggle("Turn 90° When More Fit", isOn: p.grid.rotate)
                Toggle("Keep Bleed Proportions", isOn: Binding(get: { p.wrappedValue.grid.bleedProportional ?? false },
                                                               set: { p.wrappedValue.grid.bleedProportional = $0 ? true : nil }))
                Toggle("Centre on the Sheet", isOn: p.spacing.center)
                Divider()
                Button("Back to Automatic Layout") { p.wrappedValue.manual = nil }
                    .disabled(p.wrappedValue.manual == nil)
            }
            if let a = actions {
                Divider()
                Picker("Pages", selection: Binding(get: { a.whole.wrappedValue.pagesChoice }, set: { c in
                    switch c {
                    case .one: a.whole.wrappedValue.useOneLayout()
                    case .sizes: a.addSize()
                    case .perArtwork: a.perArtwork()
                    }
                })) {
                    ForEach(PagesChoice.allCases) { Text($0.title).tag($0) }
                }
                Button("Add Another Size") { a.addSize() }
                Button("Remove These Pages") { if let g = a.group { a.whole.wrappedValue.removeGroup(g) } }
                    .disabled(a.group == nil || a.whole.wrappedValue.groups.count < 2)
            }
        }

        CommandGroup(replacing: .help) {
            Button("Repeat & Crop Help") { openWindow(id: HelpView.windowID) }
                .keyboardShortcut("?", modifiers: .command)
        }
    }

    private var isEmpty: Bool { actions?.project.wrappedValue.artwork.isEmpty ?? true }
}

// MARK: - Tabs

/// New Tab and Open in New Tab: the next project window that appears joins the tab
/// group of the window that was in front when the command was chosen.
@MainActor
enum TabRequest {
    private static var target: NSWindow?
    private static var until = Date.distantPast

    static func newTab() {
        arm()
        NSDocumentController.shared.newDocument(nil)
    }

    static func openInNewTab() {
        arm()
        NSDocumentController.shared.openDocument(nil)
    }

    private static func arm() {
        target = NSApp.keyWindow ?? NSApp.mainWindow
        until = Date().addingTimeInterval(120)
    }

    /// Called by every project window when it appears.
    static func adopt(_ window: NSWindow) {
        guard let t = target, t !== window, Date() < until, t.isVisible else { return }
        target = nil
        t.addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }
}

/// Hands the hosting window to `TabRequest` once it exists.
struct TabAdopter: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Watcher() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Watcher: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { TabRequest.adopt(window) }
        }
    }
}
