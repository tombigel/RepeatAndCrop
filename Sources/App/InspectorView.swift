// The inspector: the selected artwork's own settings. With nothing selected the
// inspector is closed.

import SwiftUI

struct InspectorView: View {
    @Binding var project: Project
    let layout: Layout
    @Bindable var workspace: Workspace
    var replace: (String) -> Void
    var link: (String) -> Void

    var body: some View {
        UnitsReader { units in
            if let id = workspace.selection, let i = project.artwork.firstIndex(where: { $0.id == id }) {
                ArtworkInspector(project: $project, index: i, layout: layout, workspace: workspace, units: units, replace: replace, link: link)
            }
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
                LabeledContent("Turn") {
                    HStack(spacing: 6) {
                        Button { turn(by: -90) } label: { Image(systemName: "rotate.left") }
                            .help("Turn the artwork 90° to the left")
                            .accessibilityLabel("Turn Left")
                        Text("\(art.quarterTurn)°").monospacedDigit().frame(minWidth: 34)
                            .accessibilityHidden(true)
                        Button { turn(by: 90) } label: { Image(systemName: "rotate.right") }
                            .help("Turn the artwork 90° to the right")
                            .accessibilityLabel("Turn Right")
                    }
                    .buttonStyle(.borderless)
                }
                .accessibilityElement(children: .contain)
                .accessibilityValue("\(art.quarterTurn) degrees")
                let shown = project.editing(group: project.groups.firstIndex { $0.artwork?.contains(art.id) ?? true })
                if Resolver.resolve(art, in: shown, info: workspace.info(art))?.autoTurned == true {
                    Text("Turned 90° to match its size. To keep it as is, turn off Match artwork orientation in Size and copies.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !ArtworkShape.fitMatters(art, in: shown, info: workspace.info(art)) {
                    Text(ArtworkShape.sameShapeNote).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
                    // The reason, visibly (not only in a tooltip).
                    Text(workspace.fileURL == nil ? "Save the project first: links are kept relative to it."
                                                  : "The file must be in the project's folder or a folder inside it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Replace File…") { replace(art.id) }
                Button("Remove from Project", role: .destructive) {
                    let name = project.artwork[index].name
                    workspace.selection = nil
                    project.artwork.remove(at: index)
                    AccessibilityNotification.Announcement("Removed \(name)").post()
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Turns the artwork itself a quarter (§4 `turn`), clockwise for positive degrees.
    private func turn(by degrees: Int) {
        let t = ((project.artwork[index].quarterTurn + degrees) % 360 + 360) % 360
        project.artwork[index].turn = t == 0 ? nil : t
        AccessibilityNotification.Announcement("Turned to \(t) degrees").post()
    }

    private func embedCopy() {
        let art = project.artwork[index]
        guard let data = workspace.data(art), let type = Project.Artwork.mimeType(of: data) else { return }
        project.artwork[index].source = .init(path: nil, page: art.source.page, data: data.base64EncodedString(), type: type)
    }

    private func fileDescription(_ art: Project.Artwork) -> String {
        guard let info = workspace.info(art) else { return workspace.isChecking(art) ? "Reading…" : "Can't be read" }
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
                        bleedModel: g.bleedModel, rotate: g.rotate, qty: 0, autoTurn: g.autoTurn)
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
