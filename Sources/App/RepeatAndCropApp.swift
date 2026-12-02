// The app: one window per project document, plus Settings. Started from main.swift
// when the binary isn't run as the command line.

import SwiftUI

struct RepeatAndCropApp: App {
    init() {
        // Start with a new empty project, not the Open dialog, when nothing is opened.
        UserDefaults.standard.register(defaults: ["NSShowAppCentricOpenPanelInsteadOfUntitledFile": false])
        ArtworkCheck.markLaunch()
        AppLaunch.mark()
        KeyboardFocus.shared.start()
        SyncWatcher.shared.start()
    }

    var body: some Scene {
        DocumentGroup(newDocument: ProjectDocument()) { file in
            ProjectWindow(document: file.$document, fileURL: file.fileURL).keyboardFocusRings()
        }
        .defaultSize(width: 1200, height: 820)
        .commands {
            ProjectCommands()
            ZoomCommands()
        }

        Settings {
            SettingsView().keyboardFocusRings()
        }

        Window("Keyboard Shortcuts", id: ShortcutsView.windowID) {
            ShortcutsView().keyboardFocusRings()
        }
        .defaultSize(width: 520, height: 680)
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
    var toggleArtworkList: () -> Void
    var toggleMessages: () -> Void
    var replace: (String) -> Void
    /// Layout presets (§11): apply one to this project, or save this project's.
    var applyLayout: (String) -> Void
    var saveLayout: () -> Void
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
    @FocusedValue(\.workspace) private var workspace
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
            Button("Artwork List") { actions?.toggleArtworkList() }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(actions == nil)
            Button("Messages") { actions?.toggleMessages() }
                .keyboardShortcut("m", modifiers: [.command, .option])
                .disabled(actions == nil)
            Divider()
            Button("Next Sheet") { if let w = workspace { w.sheetIndex = min(w.sheetCount - 1, w.sheetIndex + 1) } }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(workspace == nil || (workspace.map { $0.sheetIndex >= $0.sheetCount - 1 } ?? true))
            Button("Previous Sheet") { if let w = workspace { w.sheetIndex = max(0, w.sheetIndex - 1) } }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(workspace == nil || (workspace?.sheetIndex ?? 0) == 0)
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
            if let a = actions {
                Menu("Apply Layout") {
                    ForEach(PresetsStore.loadSeeded().listLayouts(), id: \.preset.name) { row in
                        Button(row.preset.name + (row.isDefault ? " (Default)" : "")) { a.applyLayout(row.preset.name) }
                    }
                    Divider()
                    SettingsLink { Text("Edit Layouts…") }
                }
                Button("Save Layout as Preset…") { a.saveLayout() }
                Divider()
            }
            if let p = actions?.project {
                // A native submenu: arrow keys, type-to-select and VoiceOver work whatever
                // the system's keyboard navigation setting.
                SheetSizeMenu(project: p, customSize: {
                    workspace?.openCustomSize = true
                    actions?.open(.sheet)
                })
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
                Picker("Fit", selection: Binding(get: { p.wrappedValue.artwork.first?.fit ?? .cover }, set: { f in
                    for i in p.wrappedValue.artwork.indices { p.wrappedValue.artwork[i].fit = f }
                })) {
                    Text("Cover (Fill, Crop Edges)").tag(Project.Fit.cover)
                    Text("Contain (Whole Artwork)").tag(Project.Fit.contain)
                }
                Toggle("Turn 90° When More Fit", isOn: p.grid.rotate)
                Toggle("Size Includes Bleed", isOn: Binding(get: { p.wrappedValue.grid.bleedModel == .inside },
                                                            set: { p.wrappedValue.grid.bleedModel = $0 ? .inside : .around }))
                Toggle("Keep Bleed Proportions", isOn: Binding(get: { p.wrappedValue.grid.bleedProportional ?? false },
                                                               set: { p.wrappedValue.grid.bleedProportional = $0 ? true : nil }))
                Toggle("Centre on the Sheet", isOn: p.spacing.center)
                Toggle("Background Colour", isOn: Binding(get: { p.wrappedValue.sheet.background != nil },
                                                          set: { p.wrappedValue.sheet.background = $0 ? (p.wrappedValue.sheet.background ?? "#FFFFFF") : nil }))
                Toggle("Automatic Mark Colour", isOn: Binding(get: { p.wrappedValue.marks.color == "auto" },
                                                              set: { p.wrappedValue.marks.color = $0 ? "auto" : "#000000" }))
                Toggle("White Outline on Marks", isOn: p.marks.outline)
                Divider()
                Menu("Move Selected Item") {
                    Button("Left") { workspace?.pendingNudge = CGSize(width: -1, height: 0) }.keyboardShortcut(.leftArrow, modifiers: [.command, .control])
                    Button("Right") { workspace?.pendingNudge = CGSize(width: 1, height: 0) }.keyboardShortcut(.rightArrow, modifiers: [.command, .control])
                    Button("Up") { workspace?.pendingNudge = CGSize(width: 0, height: -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .control])
                    Button("Down") { workspace?.pendingNudge = CGSize(width: 0, height: 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .control])
                }
                .disabled(workspace?.selectedItem == nil || !p.wrappedValue.groups.isEmpty)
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

        CommandMenu("Artwork") {
            if let p = actions?.project, let w = workspace {
                let arts = p.wrappedValue.artwork
                Picker("Select", selection: Binding(get: { w.selection ?? "" }, set: { w.selection = $0.isEmpty ? nil : $0 })) {
                    ForEach(arts, id: \.id) { Text($0.name).tag($0.id) }
                }
                Button("Select Next Artwork") { w.selection = step(arts.map(\.id), from: w.selection, by: 1) }
                    .keyboardShortcut("]", modifiers: [.command, .option])
                    .disabled(arts.isEmpty)
                Button("Select Previous Artwork") { w.selection = step(arts.map(\.id), from: w.selection, by: -1) }
                    .keyboardShortcut("[", modifiers: [.command, .option])
                    .disabled(arts.isEmpty)
                Button("Deselect") { w.selection = nil }
                    .keyboardShortcut("d", modifiers: [.command, .option])
                    .disabled(w.selection == nil)
                Divider()
                Button("Replace File…") { if let id = w.selection { actions?.replace(id) } }
                    .disabled(w.selection == nil)
                Button("Remove from Project") {
                    if let id = w.selection, let i = arts.firstIndex(where: { $0.id == id }) {
                        let name = arts[i].name
                        w.selection = nil
                        p.wrappedValue.artwork.remove(at: i)
                        AccessibilityNotification.Announcement("Removed \(name)").post()
                    }
                }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(w.selection == nil)
            }
        }

        CommandGroup(replacing: .appInfo) {
            Button("About \(Credits.appName)") { Credits.showAboutPanel() }
        }
        CommandGroup(replacing: .help) {
            Button("\(Credits.appName) Help") { Credits.open(Credits.docs()) }
                .keyboardShortcut("?", modifiers: .command)
            Button("Keyboard Shortcuts") { openWindow(id: ShortcutsView.windowID) }
                .keyboardShortcut("/", modifiers: .command)
            Divider()
            Button("\(Credits.appName) Home Page") { Credits.open(Credits.homePage) }
            Button("Release Notes") { Credits.open(Credits.releaseNotes) }
            Button("GitHub") { Credits.open(Credits.repo) }
            Divider()
            Button("Report a Bug…") { Credits.open(Credits.bugReport) }
            Button("Suggest a Feature…") { Credits.open(Credits.featureRequest) }
        }
    }

    private var isEmpty: Bool { actions?.project.wrappedValue.artwork.isEmpty ?? true }

    /// The id after (or before) `current` in `ids`, wrapping around.
    private func step(_ ids: [String], from current: String?, by d: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let c = current, let i = ids.firstIndex(of: c) else { return d > 0 ? ids.first : ids.last }
        return ids[(i + d + ids.count) % ids.count]
    }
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

/// Layout ▸ Sheet Size: favourites, then every size by group, then the user's own.
struct SheetSizeMenu: View {
    let project: Binding<Project>
    var customSize: () -> Void = {}

    var body: some View {
        let presets = PresetsStore.loadSeeded()
        let list = presets.listSheets()
        let current = Binding<String>(
            get: { project.wrappedValue.sheet.size.preset ?? "" },
            set: { name in
                guard let p = list.first(where: { $0.preset.name == name })?.preset else { return }
                project.wrappedValue.sheet.size = .init(w: p.w, h: p.h, preset: p.name)
            })
        let units = Units.current
        Menu("Sheet Size") {
            Section("Favourites") {
                Picker("Favourites", selection: current) {
                    ForEach(list.filter(\.favourite), id: \.preset.name) { Text("\($0.preset.name) — \(units.format($0.preset.w, $0.preset.h))").tag($0.preset.name) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            ForEach([(SheetPreset.Group.paper, "Paper"), (.photo, "Photo"), (.large, "Large and Print Shop")], id: \.1) { g, title in
                Menu(title) {
                    Picker(title, selection: current) {
                        ForEach(list.filter { !$0.custom && $0.preset.group == g }, id: \.preset.name) { Text("\($0.preset.name) — \(units.format($0.preset.w, $0.preset.h))").tag($0.preset.name) }
                    }
                    .pickerStyle(.inline)
                }
            }
            let mine = list.filter(\.custom)
            if !mine.isEmpty {
                Menu("My Sizes") {
                    Picker("My Sizes", selection: current) {
                        ForEach(mine, id: \.preset.name) { Text("\($0.preset.name) — \(units.format($0.preset.w, $0.preset.h))").tag($0.preset.name) }
                    }
                    .pickerStyle(.inline)
                }
            }
            Divider()
            Button("Custom Size…") { customSize() }
        }
    }
}

/// When the app started, for clean-up that only makes sense at launch.
enum AppLaunch {
    nonisolated(unsafe) private static var date = Date()
    static func mark() { date = Date() }
    /// The first few seconds after launch.
    static var isRecent: Bool { Date().timeIntervalSince(date) < 5 }
}
