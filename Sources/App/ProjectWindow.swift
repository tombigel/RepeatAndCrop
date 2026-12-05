// One document window: toolbar, sheet, floating bottom bar, inspector, notifications.

import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct ProjectWindow: View {
    @Binding var document: ProjectDocument
    @State private var workspace: Workspace
    /// REPEATCROP_OPEN_POPOVER=size (etc.) opens that popover at launch, so a screenshot
    /// can check it without UI scripting.
    @State private var openBar: BarItem? = ProcessInfo.processInfo.environment["REPEATCROP_OPEN_POPOVER"].flatMap(BarItem.init(rawValue:))
    /// REPEATCROP_OPEN_SETTINGS / _SHORTCUTS / _ABOUT=1 open Settings, Keyboard Shortcuts or About at launch (for screenshots).
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var showList = false
    @AppStorage(BarPosition.storageKey) private var barPosition = BarPosition.bottom.rawValue
    @State private var docStatus = DocumentStatus()
    @State private var announcedSummary: String?
    @State private var showMessages = false
    @State private var importing = false
    @State private var replacing: String?
    @State private var linking: String?
    /// Problems with files the user tried to add (not layout warnings).
    @State private var fileErrors: [Message] = []
    @State private var savingLayout = false
    @State private var layoutName = ""
    @State private var layoutSource: Project?
    /// New first artwork whose shape the item takes once its check finishes.
    @State private var adoptShapeOf: String?
    private let fileURL: URL?

    static let artworkTypes: [UTType] = [.jpeg, .png, .heic, .heif, .pdf, .svg, .gif, .webP, .bmp]

    init(document: Binding<ProjectDocument>, fileURL: URL?) {
        _document = document
        self.fileURL = fileURL
        let ws = Workspace(fileURL: fileURL)
        ws.archive = document.wrappedValue.archive
        _workspace = State(initialValue: ws)
    }

    var body: some View {
        let (layout, _) = workspace.compute(document.project)
        let messages = allMessages(layout)
        let floating = messages.filter { !workspace.dismissed.contains($0.id) }
        // With page groups, the bar and the inspector edit the group of the sheet shown.
        let group = shownGroup(layout)
        let editing = Binding(get: { document.project.editing(group: group) },
                              set: { new in change { $0.apply(new, group: group) } })
        // Split into parts so the compiler type-checks each in reasonable time (CI).
        let main = canvas(layout: layout, editing: editing, floating: floating)
            // The inspector shows only for a selected artwork (nothing selected: no sidebar).
            .inspector(isPresented: Binding(get: { workspace.selection != nil }, set: { if !$0 { workspace.selection = nil } })) { inspectorPane(layout: layout, messages: messages, editing: editing) }
            .toolbar { toolbar(messages: messages) }
        return handlers(windowed(main, editing: editing, group: group), layout: layout, floating: floating)
    }

    private func allMessages(_ layout: Layout) -> [Message] {
        let autoBG = workspace.autoBackground.flatMap { c in document.project.sheet.background == c ? c : nil }
        let auto = autoBG.map { [Message(id: "auto-background", title: "Background set to \($0)",
                                         detail: "It matches the artwork edges, so slightly off cuts don't show white.", artwork: nil)] } ?? []
        return fileErrors + auto + workspace.messages(document.project, layout: layout)
    }

    private func shownGroup(_ layout: Layout) -> Int? {
        layout.sheets.indices.contains(workspace.sheetIndex) ? layout.sheets[workspace.sheetIndex].group : layout.sheets.first?.group
    }

    private func canvas(layout: Layout, editing: Binding<Project>, floating: [Message]) -> some View {
        ZStack(alignment: .bottom) {
            Color.canvas
                .ignoresSafeArea()
                // A click off the sheet clears the selection and closes the layout panel
                // (clicks on the sheet leave the panel open, to watch it change).
                .onTapGesture {
                    workspace.selection = nil
                    if openBar != nil { BarItem.endEditing { openBar = nil } }
                }
                .accessibilityHidden(true)
            let side = barPosition == BarPosition.left.rawValue
            SheetView(project: $document.project, layout: layout, workspace: workspace,
                      bottomInset: side ? 40 : 80, sideInset: side ? 70 : 0,
                      offPaperClick: { if openBar != nil { BarItem.endEditing { openBar = nil } } })
            // Under the bar, so the layout panel opens over it.
            if document.project.artwork.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            BottomBar(project: editing, whole: wholeProject, open: $openBar, workspace: workspace)
        }
        .overlay(alignment: .bottomTrailing) {
            if !document.project.artwork.isEmpty {
                ZoomControl(workspace: workspace, sheets: max(1, layout.sheets.count))
                    .padding(.trailing, 18).padding(.bottom, 18)
            }
        }
        .overlay(alignment: .topTrailing) { notifications(Array(floating.prefix(3))) }
        .overlay(alignment: .top) {
            if let busy = workspace.busy { busyBar(busy).padding(.top, 14) }
        }
        .frame(minWidth: 720, minHeight: 560)
    }

    private func inspectorPane(layout: Layout, messages: [Message], editing: Binding<Project>) -> some View {
        InspectorView(project: editing, layout: layout, workspace: workspace,
                      replace: { id in replacing = id; importing = true },
                      link: { id in linking = id; importing = true })
            .inspectorColumnWidth(min: 250, ideal: 290, max: 380)
            // The zoomed sheet shows through, blurred, under a light tint.
            .background {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color(nsColor: .windowBackgroundColor).opacity(0.55)
                }
                .ignoresSafeArea()
            }
    }

    private func actions(editing: Binding<Project>, group: Int?) -> WindowActions {
        WindowActions(
            project: editing,
            whole: wholeProject,
            group: group,
            addSize: { workspace.wantedGroup = document.project.addSizeGroup(copying: group) },
            perArtwork: { document.project.usePagesPerArtwork(infos: infos); workspace.sheetIndex = 0 },
            addArtwork: { replacing = nil; importing = true },
            export: export,
            print: printSheets,
            open: { item in BarItem.endEditing { openBar = openBar == item ? nil : item } },
            toggleArtworkList: { showList.toggle() },
            toggleMessages: { showMessages.toggle() },
            replace: { id in replacing = id; importing = true },
            applyLayout: { name in applyLayout(name) },
            saveLayout: { layoutName = ""; layoutSource = editing.wrappedValue; savingLayout = true })
    }

    /// §11 Apply. With page groups only the sheet, spacing and marks show a change.
    private func applyLayout(_ name: String) {
        guard let l = PresetsStore.loadSeeded().layout(named: name) else { return }
        document.project = Presets.apply(l.layout, to: document.project)
        if !document.project.groups.isEmpty {
            fileErrors.removeAll { $0.id == "layout-groups" }
            fileErrors.append(Message(id: "layout-groups", title: "“\(l.name)” changed the sheet, spacing and crop marks",
                                      detail: "Each page group keeps its own size and copies.", artwork: nil))
        }
    }

    private func saveLayout() {
        let name = layoutName.trimmingCharacters(in: .whitespaces)
        guard let source = layoutSource, !name.isEmpty else { return }
        var presets = PresetsStore.loadSeeded()
        do {
            try presets.saveLayout(.init(name: name, layout: LayoutSettings(source)))
            try PresetsStore.save(presets)
        } catch {
            fileErrors.append(Message(id: "layout:\(UUID().uuidString)", title: "The layout couldn't be saved",
                                      detail: (error as? ProjectError)?.message ?? error.localizedDescription, artwork: nil))
        }
    }

    private func windowed<V: View>(_ view: V, editing: Binding<Project>, group: Int?) -> some View {
        view
            .background(WindowReader { docStatus.attach($0); TabRequest.adopt($0) })
            .focusedSceneValue(\.workspace, workspace)
            .focusedSceneValue(\.windowActions, actions(editing: editing, group: group))
            // Launched to open a file, AppKit may still make the empty project new
            // launches start with: close it once a real document is open and this one is
            // untouched (no file, no artwork, no edits). Only at launch: File ▸ New and
            // New Tab later make windows like this on purpose.
            .task {
                guard AppLaunch.isRecent else { return }
                try? await Task.sleep(for: .milliseconds(800))
                guard fileURL == nil, document.project.artwork.isEmpty, let window = docStatus.window,
                      window.isDocumentEdited == false,
                      NSDocumentController.shared.documents.contains(where: { $0.fileURL != nil }) else { return }
                window.close()
            }
            .onAppear {
                let env = ProcessInfo.processInfo.environment
                if env["REPEATCROP_OPEN_SETTINGS"] != nil { openSettings() }
                if env["REPEATCROP_OPEN_SHORTCUTS"] != nil { openWindow(id: ShortcutsView.windowID) }
                if env["REPEATCROP_OPEN_ABOUT"] != nil { Credits.showAboutPanel() }
            }
            .alert("Save Layout as Preset", isPresented: $savingLayout) {
                TextField("Name", text: $layoutName)
                Button("Save") { saveLayout() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The sheet, size and copies, bleed and spacing, and crop marks. A layout with the same name is replaced.")
            }
    }

    private func handlers<V: View>(_ view: V, layout: Layout, floating: [Message]) -> some View {
        view
            .onChange(of: document.project.artwork.map(\.id)) {
                change { $0.syncPerArtworkGroups(infos: infos) }
                matchBackground()
            }
            .onChange(of: layout.sheets.count, initial: true) { _, n in workspace.sheetCount = max(1, n) }
            // Edge colors are worked out in the background; check the background again then.
            .onChange(of: workspace.edgesVersion) { matchBackground() }
            // Artwork checks finish in the background: size groups and the first artwork's shape then.
            .onChange(of: workspace.checksVersion) {
                if let id = adoptShapeOf, let art = document.project.artwork.first(where: { $0.id == id }), !workspace.isChecking(art) {
                    adoptShapeOf = nil
                    if let info = workspace.info(art) { change { $0.adoptShape(of: info.turned(for: art)) } }
                }
                change { $0.syncPerArtworkGroups(infos: infos) }
            }
            .onChange(of: layout.sheets.map(\.group)) { _, groups in
                // A group just added: show its first sheet.
                if let wanted = workspace.wantedGroup, let i = groups.firstIndex(of: wanted) {
                    workspace.sheetIndex = i
                    workspace.wantedGroup = nil
                }
            }
            .task(id: PreviewKey(project: document.project, density: workspace.previewDensity(for: document.project),
                                 sheet: workspace.sheetIndex, checks: workspace.checksVersion)) {
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                let p = document.project
                await workspace.refreshPreview(p, density: workspace.previewDensity(for: p))
            }
            .onChange(of: fileURL) { _, url in workspace.fileURL = url }
            // Untitled: named after the artwork, which Save then suggests.
            .onChange(of: document.project.artwork.map(\.name), initial: true) { _, names in
                docStatus.suggestedName = ExportName.save(artworkNames: names)
            }
            // VoiceOver: say when a change alters the result (copies or sheets), once it settles.
            .task(id: resultSummary(layout)) {
                let summary = resultSummary(layout)
                guard let last = announcedSummary else { announcedSummary = summary; return }
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, summary != last else { return }
                announcedSummary = summary
                AccessibilityNotification.Announcement(summary).post()
            }
            // Once the job has been still for 2 s, build the print PDF in the background.
            .task(id: PrintKey(project: document.project, checks: workspace.checksVersion)) {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await workspace.prebuildPrintPDF(document.project)
            }
            .onChange(of: floating.map(\.id)) { old, _ in
                for m in floating where !old.contains(m.id) {
                    AccessibilityNotification.Announcement("\(m.title). \(m.detail)").post()
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.artworkTypes,
                          allowsMultipleSelection: replacing == nil && linking == nil) { result in
                if case .success(let urls) = result {
                    if let id = linking, let url = urls.first { link(id, to: url) } else { add(urls) }
                }
                replacing = nil
                linking = nil
            }
            .dropDestination(for: URL.self) { urls, _ in
                add(urls)
                return true
            }
    }

    private func resultSummary(_ layout: Layout) -> String {
        let copies = layout.sheets.reduce(0) { $0 + $1.items.count }
        let sheets = max(1, layout.sheets.count)
        return "\(copies) \(copies == 1 ? "copy" : "copies") on \(sheets) \(sheets == 1 ? "sheet" : "sheets")"
    }

    /// Floating progress while printing or exporting is being prepared.
    private func busyBar(_ busy: Workspace.Busy) -> some View {
        HStack(spacing: 12) {
            Text(busy.title)
            ProgressView(value: busy.progress).frame(width: 140)
            Button("Cancel") { workspace.cancelBusy() }
                .keyboardShortcut(.cancelAction)
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.floatingSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .floatingBorder(14)
        .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(busy.title) \(Int(busy.progress * 100)) percent")
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(messages: [Message]) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            DocumentTitleView(status: docStatus).focusEffectDisabled()   // the style draws a subtler ring
        }
        .withoutGlass()
        ToolbarItem(placement: .navigation) {
            Button { showList.toggle() } label: {
                HStack(spacing: 6) {
                    // Up to three thumbnails, overlapping, then the count.
                    HStack(spacing: -8) {
                        ForEach(document.project.artwork.prefix(3), id: \.id) { art in
                            ArtworkThumb(image: workspace.thumbnail(art), height: 16)
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1))
                        }
                    }
                    let n = document.project.artwork.count
                    Text(n == 0 ? "No artwork" : "\(n) \(n == 1 ? "artwork" : "artworks")")
                }
            }
            .buttonStyle(ToolbarTextButtonStyle())
            .toolTip("Artwork list (⌥⌘L)")
            .accessibilityLabel("Artwork list, \(document.project.artwork.count) artworks")
            .popover(isPresented: $showList, arrowEdge: .bottom) { artworkList.frame(width: 340).popoverSurface() }
            .focusEffectDisabled()   // the style draws a subtler ring
        }
        .withoutGlass()
        ToolbarItem(placement: .navigation) {
            Button { replacing = nil; importing = true } label: { Label("Add Artwork", systemImage: "plus").labelStyle(.iconOnly) }
                .buttonStyle(ToolbarTextButtonStyle())
                .toolTip("Add artwork (⇧⌘A)")
                .focusEffectDisabled()   // the style draws a subtler ring
        }
        .withoutGlass()
        FlexibleToolbarSpace()
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 0) {
                Button { docStatus.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly) }
                    .buttonStyle(ToolbarTextButtonStyle())
                    .disabled(!docStatus.canUndo)
                    .toolTip("Undo (⌘Z)")
                Button { docStatus.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward").labelStyle(.iconOnly) }
                    .buttonStyle(ToolbarTextButtonStyle())
                    .disabled(!docStatus.canRedo)
                    .toolTip("Redo (⇧⌘Z)")
                Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 1, height: 18).padding(.horizontal, 8)
                    .accessibilityHidden(true)
                Button { printSheets() } label: { Label("Print", systemImage: "printer").labelStyle(.titleAndIcon) }
                    .buttonStyle(ToolbarTextButtonStyle())
                    .toolTip("Print (⌘P)")
                    .disabled(document.project.artwork.isEmpty)
                Button { export() } label: { Label("Export", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon) }
                    .buttonStyle(ToolbarTextButtonStyle())
                    .toolTip("Export as PDF or images (⌘E)")
                    .disabled(document.project.artwork.isEmpty)
            }
            .focusEffectDisabled()   // the style draws a subtler ring
        }
        .withoutGlass()
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 0) {
                SettingsLink { Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly) }
                    .buttonStyle(ToolbarTextButtonStyle())
                    .toolTip("Settings (⌘,)")
                Button { Credits.open(Credits.docs()) } label: { Label("Help", systemImage: "questionmark.circle").labelStyle(.iconOnly) }
                    .buttonStyle(ToolbarTextButtonStyle())
                    .toolTip("Help Docs Site (⌘?)")
                // Only when there are messages; otherwise View ▸ Messages (⌥⌘M).
                if !messages.isEmpty {
                    Button { showMessages.toggle() } label: {
                        Label("\(messages.count)", systemImage: "bell.badge").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(ToolbarTextButtonStyle())
                    .accessibilityLabel("Messages, \(messages.count)")
                    .toolTip("\(messages.count) messages")
                }
            }
            // On the group, so View ▸ Messages opens it with or without the bell.
            .popover(isPresented: $showMessages, arrowEdge: .bottom) { messageList(messages).frame(width: 340).popoverSurface() }
            .focusEffectDisabled()   // the style draws a subtler ring
        }
        .withoutGlass()
    }

    private var artworkList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Artwork").font(.headline).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            if document.project.artwork.isEmpty {
                Text("No artwork yet.").foregroundStyle(.secondary)
            }
            let placedLayout = workspace.compute(document.project).0
            ForEach(Array(document.project.artwork.enumerated()), id: \.element.id) { i, art in
                let placed = placedLayout.sheets.flatMap(\.items).filter { $0.artwork == art.id }.count
                HStack(spacing: 8) {
                    ArtworkThumb(image: workspace.thumbnail(art))
                    Button { workspace.selection = art.id; showList = false } label: {
                        Text(art.name).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(workspace.selection == art.id ? .isSelected : [])
                    if art.override == nil {
                        Text(art.copies == nil ? "auto · \(placed)" : "× \(placed)")
                            .foregroundStyle(.secondary).monospacedDigit()
                            .accessibilityHidden(true)
                        Stepper("Copies of \(art.name)",
                                onIncrement: { document.project.artwork[i].copies = min(5000, (art.copies ?? placed) + 1) },
                                onDecrement: { document.project.artwork[i].copies = max(0, (art.copies ?? placed) - 1) })
                            .labelsHidden()
                            .accessibilityValue(art.copies == nil ? "automatic, \(placed)" : "\(placed)")
                        if art.copies != nil {
                            Button { document.project.artwork[i].copies = nil } label: {
                                Image(systemName: "arrow.uturn.backward").frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                                .buttonStyle(.borderless)
                                .help("Back to the shared count")
                                .accessibilityLabel("Use the shared count for \(art.name)")
                        }
                    } else {
                        Text("× \(placed)").foregroundStyle(.secondary).monospacedDigit()
                            .accessibilityLabel("\(placed) \(placed == 1 ? "copy" : "copies")")
                    }
                }
                .padding(.vertical, 4).padding(.horizontal, 8)
                .background(workspace.selection == art.id ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }
            Divider().padding(.vertical, 4)
            Button("Add Artwork…") { showList = false; replacing = nil; importing = true }
                .buttonStyle(.link)
        }
        .padding(12)
    }

    private func messageList(_ messages: [Message]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Messages").font(.headline).accessibilityAddTraits(.isHeader)
            if messages.isEmpty { Text("Nothing to report.").foregroundStyle(.secondary) }
            ForEach(messages) { m in
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.title).fontWeight(.medium)
                    Text(m.detail).font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
    }

    // MARK: Notifications and empty state

    private func notifications(_ list: [Message]) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(list) { m in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: m.id == "auto-background" ? "paintpalette.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(m.id == "auto-background" ? Color.accentColor : Color.orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.title).fontWeight(.semibold)
                        Text(m.detail).font(.callout).foregroundStyle(.secondary)
                        if m.id == "app-updated" {
                            Button("Restart \(SettingsFile.appName)") { AppRestart.restart() }
                                .buttonStyle(.link)
                        }
                        if m.id == "auto-background" {
                            Button("Remove background") {
                                document.project.sheet.background = nil
                                workspace.autoBackground = nil
                                workspace.autoBackgroundDeclined = true
                            }
                            .buttonStyle(.link)
                        }
                        if let id = m.artwork, document.project.artwork.contains(where: { $0.id == id }) {
                            Button("Show") { workspace.selection = id }
                                .buttonStyle(.link)
                                .accessibilityLabel("Show \(document.project.artwork.first { $0.id == id }?.name ?? "the artwork")")
                        }
                    }
                    Spacer(minLength: 0)
                    Button {
                        workspace.dismissed.insert(m.id)
                        fileErrors.removeAll { $0.id == m.id }
                    } label: { Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Dismiss \(m.title)")
                }
                .padding(12)
                .frame(width: 300)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .floatingBorder(12)
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .accessibilityElement(children: .contain)
            }
        }
        .padding(16)
    }

    /// A small splash for a new project: the app's icon, name and tagline (as on the website),
    /// then where to drop artwork.
    private var emptyState: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 88, height: 88)
                    .accessibilityHidden(true)
                Text("Repeat & Crop").font(.title.weight(.bold))
                Text("Fill a sheet with your artwork. Print it. Cut it.")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Divider().padding(.vertical, 20)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down.on.square").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Drop artwork here").font(.headline)
                }
                Text("JPEG, PNG, HEIC, PDF or SVG").font(.callout).foregroundStyle(.secondary)
                Button("Choose Files…") { replacing = nil; importing = true }
                    .controlSize(.large)
                    .padding(.top, 6)
            }
        }
        .multilineTextAlignment(.center)
        .frame(width: 280)
        .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Inspect results by artwork id, for sizing groups to their artwork.
    private var infos: [String: ArtworkInfo] {
        Dictionary(document.project.artwork.compactMap { a in workspace.info(a).map { (a.id, $0) } }, uniquingKeysWith: { x, _ in x })
    }

    // MARK: Actions

    private func add(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            // Only the kind is sniffed here; the file is read and drawn in the artwork check
            // (a helper process), which reports artwork it refuses.
            guard let data = Inspector.read(url: url), let type = Project.Artwork.mimeType(of: data) else {
                fileErrors.append(Message(id: "file:\(UUID().uuidString)", title: "\(name) can't be used",
                                          detail: "Use a JPEG, PNG, HEIC, PDF or SVG file under 200 MB.", artwork: nil))
                continue
            }
            let source = Project.Source(path: nil, page: nil, data: data.base64EncodedString(), type: type)
            if let id = replacing, let i = document.project.artwork.firstIndex(where: { $0.id == id }) {
                document.project.artwork[i].source = source
                document.project.artwork[i].name = String(name.prefix(256))
                replacing = nil
            } else {
                let used = Set(document.project.artwork.map(\.id))
                let id = (1...).lazy.map { "a\($0)" }.first { !used.contains($0) }!
                // The first artwork sets the item's shape (once its check has read it).
                if document.project.artwork.isEmpty { adoptShapeOf = id }
                document.project.artwork.append(.init(id: id, name: String(name.prefix(256)), source: source, fit: .cover, override: nil))
                if document.project.manual != nil {
                    fileErrors.append(Message(id: "pinned:\(id)", title: "\(name) isn't on a sheet yet",
                                              detail: "Items are pinned. Choose Back to automatic to place new artwork.", artwork: id))
                }
            }
        }
    }

    /// Settings ▸ General ▸ Artwork ▸ Match background to artwork edges: when every artwork has one solid
    /// edge color and there's no background yet, use it and say so.
    /// Changes the project only when the result differs: any write to the document,
    /// even of an equal value, marks it edited ("Edited", an Undo step, an autosave),
    /// and these run on their own when artwork checks finish, e.g. right after opening.
    private func change(_ edit: (inout Project) -> Void) {
        var p = document.project
        edit(&p)
        if p != document.project { document.project = p }
    }

    /// The whole project for the bar and menus, writing only real changes (see `change`).
    private var wholeProject: Binding<Project> {
        Binding(get: { document.project }, set: { new in change { $0 = new } })
    }

    private func matchBackground() {
        guard AppDefaults.autoBackground, !workspace.autoBackgroundDeclined, document.project.sheet.background == nil,
              let color = workspace.sharedEdgeColor(document.project) else { return }
        document.project.sheet.background = color
        workspace.autoBackground = color
        workspace.dismissed.remove("auto-background")
    }

    /// Links an artwork to a file in the project's folder (or below), by relative path (§4, §13).
    private func link(_ id: String, to url: URL) {
        guard let folder = fileURL?.deletingLastPathComponent(), let i = document.project.artwork.firstIndex(where: { $0.id == id }) else { return }
        guard let rel = ArtworkLoader.relativePath(of: url, to: folder) else {
            fileErrors.append(Message(id: "link:\(UUID().uuidString)", title: "\(url.lastPathComponent) can't be linked",
                                      detail: "Linked files must be in the project's folder or a folder inside it.", artwork: id))
            return
        }
        // Only sniffed here: the artwork check reads it in the helper (never in the app).
        guard let data = Inspector.read(url: url), Project.Artwork.mimeType(of: data) != nil else {
            fileErrors.append(Message(id: "link:\(UUID().uuidString)", title: "\(url.lastPathComponent) can't be used",
                                      detail: "Use a JPEG, PNG, HEIC, PDF or SVG file under 200 MB.", artwork: id))
            return
        }
        document.project.artwork[i].source = .init(path: rel, page: document.project.artwork[i].source.page, data: nil, type: nil)
    }

    private func export() {
        Exporter.run(project: document.project, workspace: workspace,
                     projectName: fileURL?.deletingPathExtension().lastPathComponent,
                     window: docStatus.window ?? NSApp.keyWindow) { reason in
            fileErrors.append(Message(id: "export:\(UUID().uuidString)", title: "The export didn't finish", detail: reason))
        }
    }

    /// Print: uses the print PDF built ahead when it's ready; otherwise builds it with a
    /// progress bar first.
    private func printSheets() {
        let project = document.project
        if let ready = workspace.readyPrintPDF(for: project) { showPrintPanel(ready); return }
        workspace.whenChecked(project) {
            let (layout, marks) = workspace.compute(project)
            let sources = workspace.sources(project), samples = workspace.sampleSources(project)
            workspace.runBusy("Preparing for print…", work: { progress, cancelled in
                let r = PDFRenderer.render(project, layout: layout, marks: marks, sources: sources, samples: samples,
                                           progress: progress, isCancelled: cancelled)
                if cancelled() { throw CancellationError() }
                return r.pdf
            }, done: { result in
                if case .success(let pdf)? = result { showPrintPanel(pdf) }
            })
        }
    }

    private func showPrintPanel(_ data: Data) {
        // This project's window, even if another app is in front by now.
        guard let pdf = PDFDocument(data: data), let window = docStatus.window ?? NSApp.keyWindow else { return }
        let geometry = SheetGeometry(document.project)
        let k = PDFRenderer.pointsPerMM
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.orientation = geometry.width > geometry.height ? .landscape : .portrait
        info.paperSize = NSSize(width: min(geometry.width, geometry.height) * k, height: max(geometry.width, geometry.height) * k)
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        guard let op = pdf.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: false) else { return }
        op.jobTitle = fileURL?.deletingPathExtension().lastPathComponent ?? "Repeat & Crop"
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}

// MARK: - Toolbar look

extension ToolbarContent {
    /// On macOS 26 and later, no shared glass capsule behind the item.
    @ToolbarContentBuilder
    func withoutGlass() -> some ToolbarContent {
        if #available(macOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// A quiet toolbar button: no fill until hovered or pressed, balanced padding. Every
/// toolbar action has the same weight.
struct ToolbarTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration)
    }

    private struct StyledLabel: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .frame(minWidth: 28, minHeight: 26)
                .background(Color.primary.opacity(configuration.isPressed ? 0.16 : hovering && enabled ? 0.08 : 0),
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .opacity(enabled ? 1 : 0.4)
                .overlay(SubtleFocusRing(cornerRadius: 7))
                .onHover { hovering = $0 }
        }
    }
}

/// Pushes the actions to the right edge now that the system title is hidden.
struct FlexibleToolbarSpace: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible)
        } else {
            ToolbarItem(placement: .principal) { Spacer() }
        }
    }
}

/// What the preview pictures depend on: the job and their sharpness.
struct PreviewKey: Equatable {
    var project: Project
    var density: Double
    var sheet: Int
    /// Artwork checks finished (new artwork becomes drawable).
    var checks: Int
}

/// What the print PDF built ahead depends on.
struct PrintKey: Equatable {
    var project: Project
    var checks: Int
}
