// The inspector: project information when nothing is selected, the selected
// artwork's own settings otherwise.

import SwiftUI

struct InspectorView: View {
    @Binding var project: Project
    let layout: Layout
    let messages: [Message]
    @Bindable var workspace: Workspace
    var replace: (String) -> Void
    var link: (String) -> Void
    var open: (BarItem) -> Void = { _ in }
    var export: () -> Void = {}
    var print: () -> Void = {}

    var body: some View {
        UnitsReader { units in
            if let id = workspace.selection, let i = project.artwork.firstIndex(where: { $0.id == id }) {
                ArtworkInspector(project: $project, index: i, layout: layout, workspace: workspace, units: units, replace: replace, link: link)
            } else {
                ProjectInfo(project: $project, layout: layout, messages: messages, workspace: workspace, units: units,
                            open: open, export: export, print: print)
            }
        }
    }
}

/// Nothing selected: a short summary, the artwork, and one tip with a way to act on it.
private struct ProjectInfo: View {
    @Binding var project: Project
    let layout: Layout
    let messages: [Message]
    let workspace: Workspace
    let units: Units
    @Environment(\.openWindow) private var openWindow
    @AppStorage("helpTopic") private var helpTopic = "start"

    var open: (BarItem) -> Void
    var export: () -> Void
    var print: () -> Void

    var body: some View {
        let geometry = SheetGeometry(project)
        let placed = layout.sheets.reduce(0) { $0 + $1.items.count }
        let sheets = max(1, layout.sheets.count)
        let used = layout.sheets.flatMap(\.items).reduce(0.0) { $0 + $1.w * $1.h }
        let paper = Double(sheets) * geometry.width * geometry.height
        let percent = Int((used / paper * 100).rounded())
        let shared = Resolver.resolve(.init(id: "shared", name: "", source: .init(path: "x"), fit: .cover, override: nil), in: project, info: nil)

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // The job at a glance.
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(placed) \(placed == 1 ? "copy" : "copies") on \(sheets) \(sheets == 1 ? "sheet" : "sheets")")
                            .font(.title3.weight(.semibold))
                        ProgressView(value: min(1, max(0, used / paper)))
                            .progressViewStyle(.linear)
                            .tint(percent >= 70 ? .green : percent >= 45 ? .accentColor : .orange)
                        Text("\(percent)% of the paper is used").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)

                    // Setup: the bottom bar's settings as rows; each opens its popover.
                    section("Setup") {
                        row(.sheet, "Sheet", sheetValue(geometry))
                        row(.size, "Size and copies", sizeValue(shared))
                        row(.spacing, "Bleed and spacing", spacingValue())
                        row(.marks, "Crop marks", MarksPreset.of(project.marks).label, last: true)
                    }

                    if !project.artwork.isEmpty {
                        section("Artwork") {
                            ForEach(Array(project.artwork.enumerated()), id: \.element.id) { i, art in
                                Button { workspace.selection = art.id } label: {
                                    HStack(spacing: 10) {
                                        ArtworkThumb(image: workspace.thumbnail(art), height: 24)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(art.name).lineLimit(1)
                                            Text(quality(art)).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(InspectorRowStyle())
                                .accessibilityHint("Shows its own settings")
                                if i < project.artwork.count - 1 { Divider().padding(.leading, 10) }
                            }
                        }
                    }

                    tipCard(percent: percent)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Output, always at hand.
            Divider()
            HStack(spacing: 8) {
                Button { print() } label: { Label("Print…", systemImage: "printer").frame(maxWidth: .infinity) }
                Button { export() } label: { Label("Export…", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
            .disabled(project.artwork.isEmpty)
            .padding(12)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func row(_ item: BarItem, _ title: String, _ value: String, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            Button { open(item) } label: {
                HStack(spacing: 10) {
                    BarIcon(item: item).frame(width: 16, height: 16).foregroundStyle(Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                        Text(value).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(InspectorRowStyle())
            .accessibilityLabel("\(title), \(value)")
            .accessibilityHint("Opens its settings")
            if !last { Divider().padding(.leading, 36) }
        }
    }

    private func sheetValue(_ g: SheetGeometry) -> String {
        "\(project.sheet.size.preset ?? "Custom") \(project.sheet.orientation.rawValue) · \(units.format(g.width, g.height))"
    }

    private func sizeValue(_ r: ResolvedArtwork?) -> String {
        let copies: String
        switch project.copies.mode {
        case .auto: copies = "Auto copies"
        case .fill: copies = "Fill the sheet"
        case .exact: copies = "\(project.copies.n) of each"
        }
        guard let r else { return copies }
        return "\(units.format(r.trimWidth, r.trimHeight)) · \(copies)"
    }

    private func spacingValue() -> String {
        let bleed = project.grid.bleed > 0 ? "\(units.format(project.grid.bleed)) bleed" : "No bleed"
        let gaps = project.spacing.gapX == project.spacing.gapY
            ? "\(units.format(project.spacing.gapX)) gaps" : "gaps \(units.format(project.spacing.gapX)) × \(units.format(project.spacing.gapY))"
        return "\(bleed) · \(gaps)"
    }

    private func summary(shared: ResolvedArtwork?, percent: Int) -> String {
        let sheet = "\(project.sheet.size.preset ?? "custom") \(project.sheet.orientation.rawValue)"
        guard let r = shared else { return "On \(sheet)." }
        var text = "\(units.format(r.trimWidth, r.trimHeight)) on \(sheet)"
        if r.bleed > 0 { text += ", with \(units.format(project.grid.bleed)) bleed" }
        return text + ". \(percent)% of the paper is used."
    }

    // MARK: Tip

    private struct Tip {
        var text: String
        var action: String?
        var run: (() -> Void)?
        var topic: String
    }

    /// One suggestion that fits the project now, most useful first.
    private func tip(percent: Int) -> Tip {
        if project.artwork.isEmpty {
            return Tip(text: "Drop JPEG, PNG, PDF or SVG files on the window to start.", topic: "start")
        }
        if let m = messages.first {
            return Tip(text: "\(m.title). \(m.detail)", action: m.artwork == nil ? nil : "Show", run: m.artwork.map { id in { workspace.selection = id } }, topic: "start")
        }
        if project.grid.bleed == 0 {
            return Tip(text: "No bleed: a cut that is slightly off will show a white edge.", action: "Add 3 mm Bleed",
                       run: { project.grid.bleed = 3 }, topic: "bleed")
        }
        if !project.marks.outer.enabled && !project.marks.inner.enabled {
            return Tip(text: "No crop marks: nothing shows where to cut.", action: "Add Marks at the Page Edges",
                       run: { MarksPreset.guillotine.apply(to: &project.marks) }, topic: "marks")
        }
        if percent < 50 && !project.grid.rotate {
            return Tip(text: "Only \(percent)% of the paper is used. Turning items may fit more.", action: "Allow Turning",
                       run: { project.grid.rotate = true }, topic: "size")
        }
        if project.manual != nil {
            return Tip(text: "Items are pinned where you put them; new artwork isn't placed until the layout is automatic again.",
                       action: "Back to Automatic", run: { project.manual = nil }, topic: "place")
        }
        return Tip(text: "Drag an item to place it by hand, or select it and use the arrow keys.", topic: "place")
    }

    private func tipCard(percent: Int) -> some View {
        let t = tip(percent: percent)
        return VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(t.text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lightbulb").foregroundStyle(.yellow)
            }
            HStack(spacing: 12) {
                if let action = t.action, let run = t.run {
                    Button(action, action: run).controlSize(.small)
                }
                Button("Learn More") { helpTopic = t.topic; openWindow(id: HelpView.windowID) }
                    .buttonStyle(.link)
                    .font(.callout)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private func quality(_ art: Project.Artwork) -> String {
        guard let info = workspace.info(art) else { return "Can't be read" }
        let placed = layout.sheets.flatMap(\.items).filter { $0.artwork == art.id }.count
        let count = "\(placed) \(placed == 1 ? "copy" : "copies")"
        switch info.kind {
        case .vector:
            return "Vector · \(count)"
        case .raster:
            let px = "\(Int(info.pixelWidth ?? 0)) × \(Int(info.pixelHeight ?? 0)) px"
            let dpi = Resolver.resolve(art, in: project, info: info)?.dpi.map { " · \(Int($0.rounded())) dpi" } ?? ""
            return "\(px)\(dpi) · \(count)"
        }
    }
}

private struct ArtworkInspector: View {
    @Binding var project: Project
    let index: Int
    let layout: Layout
    let workspace: Workspace
    let units: Units
    var replace: (String) -> Void
    var link: (String) -> Void

    var body: some View {
        let art = project.artwork[index]
        let linked = art.source.data == nil && art.source.path.map { workspace.archive[$0] == nil } ?? false
        let placed = layout.sheets.flatMap(\.items).filter { $0.artwork == art.id }.count
        Form {
            Section {
                HStack(spacing: 12) {
                    ArtworkThumb(image: workspace.thumbnail(art), height: 40)
                    TextField("Name", text: $project.artwork[index].name)
                }
                LabeledContent("File", value: fileDescription(art))
                LabeledContent("On the sheets", value: "\(placed) \(placed == 1 ? "copy" : "copies")")
            }
            Section("This artwork") {
                Picker("Fit", selection: $project.artwork[index].fit) {
                    Text("Cover").tag(Project.Fit.cover)
                    Text("Contain").tag(Project.Fit.contain)
                }
                .pickerStyle(.segmented)
                if !project.groups.isEmpty {
                    Text("With page groups, each group sets its own size and copies: show its pages and use the bar.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                Toggle("Own size and bleed", isOn: ownSettings)
                if let o = project.artwork[index].override {
                    SizeField(w: overrideBinding(\.w, default: o.w), h: overrideBinding(\.h, default: o.h))
                    LengthField(title: "Bleed", mm: overrideBinding(\.bleed, default: o.bleed), range: 0...100)
                    CountField(title: "Copies (0 fills)", value: qty, range: 0...5000)
                } else {
                    Text("Uses the shared size and bleed from the bar.").font(.callout).foregroundStyle(.secondary)
                    Toggle("Own number of copies", isOn: ownCount(placed))
                    if project.artwork[index].copies != nil {
                        CountField(title: "Copies", value: copies, range: 0...5000)
                    }
                }
                }
            }
            Section("File") {
                LabeledContent("Kept", value: linked ? "Linked: \(art.source.path ?? "")" : "In the project")
                if linked {
                    Button("Keep a Copy in the Project") { embedCopy() }
                        .disabled(workspace.data(art) == nil)
                } else {
                    Button("Link to the File Instead…") { link(art.id) }
                        .disabled(workspace.fileURL == nil)
                        .help(workspace.fileURL == nil ? "Save the project first: links are kept relative to it." : "The file must be in the project's folder or a folder inside it.")
                }
                Button("Replace File…") { replace(art.id) }
                Button("Remove from Project", role: .destructive) {
                    workspace.selection = nil
                    project.artwork.remove(at: index)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func embedCopy() {
        let art = project.artwork[index]
        guard let data = workspace.data(art), let type = Project.Artwork.mimeType(of: data) else { return }
        project.artwork[index].source = .init(path: nil, page: art.source.page, data: data.base64EncodedString(), type: type)
    }

    private func fileDescription(_ art: Project.Artwork) -> String {
        guard let info = workspace.info(art) else { return "Can't be read" }
        switch info.kind {
        case .vector: return "Vector · \(units.format(info.pageWidth ?? 0, info.pageHeight ?? 0))"
        case .raster: return "\(Int(info.pixelWidth ?? 0)) × \(Int(info.pixelHeight ?? 0)) px"
        }
    }

    private var ownSettings: Binding<Bool> {
        Binding(get: { project.artwork[index].override != nil }, set: { on in
            let g = project.grid
            project.artwork[index].override = on
                ? .init(sizing: .fixed, w: g.w, h: g.h, preset: g.preset, perSheet: g.perSheet, bleed: g.bleed,
                        bleedModel: g.bleedModel, rotate: g.rotate, qty: 0)
                : nil
        })
    }

    private func overrideBinding(_ key: WritableKeyPath<Project.Override, Double>, default value: Double) -> Binding<Double> {
        Binding(get: { project.artwork[index].override?[keyPath: key] ?? value },
                set: { project.artwork[index].override?[keyPath: key] = $0 })
    }

    private func ownCount(_ placed: Int) -> Binding<Bool> {
        Binding(get: { project.artwork[index].copies != nil }, set: { project.artwork[index].copies = $0 ? max(1, placed) : nil })
    }

    private var copies: Binding<Int> {
        Binding(get: { project.artwork[index].copies ?? 0 }, set: { project.artwork[index].copies = $0 })
    }

    private var qty: Binding<Int> {
        Binding(get: { project.artwork[index].override?.qty ?? 0 }, set: { project.artwork[index].override?.qty = $0 })
    }
}

/// A list row inside a rounded group: a light highlight on hover and press.
struct InspectorRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }
    private struct Row: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(Color.primary.opacity(configuration.isPressed ? 0.1 : hovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8))
                .onHover { hovering = $0 }
        }
    }
}
