// The inspector: project information when nothing is selected, the selected
// artwork's own settings otherwise.

import SwiftUI

struct InspectorView: View {
    @Binding var project: Project
    let layout: Layout
    let messages: [Message]
    @Bindable var workspace: Workspace
    var replace: (String) -> Void

    var body: some View {
        UnitsReader { units in
            if let id = workspace.selection, let i = project.artwork.firstIndex(where: { $0.id == id }) {
                ArtworkInspector(project: $project, index: i, layout: layout, workspace: workspace, units: units, replace: replace)
            } else {
                ProjectInfo(project: project, layout: layout, messages: messages, workspace: workspace, units: units)
            }
        }
    }
}

private struct ProjectInfo: View {
    let project: Project
    let layout: Layout
    let messages: [Message]
    let workspace: Workspace
    let units: Units

    var body: some View {
        let geometry = SheetGeometry(project)
        let placed = layout.sheets.reduce(0) { $0 + $1.items.count }
        let used = layout.sheets.flatMap(\.items).reduce(0.0) { $0 + $1.w * $1.h }
        let paper = Double(max(1, layout.sheets.count)) * geometry.width * geometry.height
        let shared = Resolver.resolve(.init(id: "shared", name: "", source: .init(path: "x"), fit: .cover, override: nil), in: project, info: nil)

        Form {
            Section {
                Text("Nothing selected. Click an artwork to edit it.").foregroundStyle(.secondary)
            }
            Section("Result") {
                LabeledContent("Sheets", value: "\(layout.sheets.count)")
                LabeledContent("Copies", value: "\(placed)")
                if let r = shared {
                    LabeledContent("Cut size", value: units.format(r.trimWidth, r.trimHeight))
                    if r.bleed > 0 { LabeledContent("With bleed", value: units.format(r.boxWidth, r.boxHeight)) }
                }
                LabeledContent("Paper used", value: "\(Int((used / paper * 100).rounded()))%")
            }
            Section("Sheet") {
                LabeledContent("Size", value: "\(project.sheet.size.preset ?? "Custom") \(project.sheet.orientation.rawValue)")
                LabeledContent("Dimensions", value: units.format(geometry.width, geometry.height))
                LabeledContent("Printable area", value: units.format(geometry.printableWidth, geometry.printableHeight))
                LabeledContent("Background", value: project.sheet.background ?? "None")
            }
            Section("Artwork") {
                if project.artwork.isEmpty {
                    Text("Drop JPEG, PNG, PDF or SVG files on the window, or click Add.").foregroundStyle(.secondary)
                }
                ForEach(project.artwork, id: \.id) { art in
                    Button { workspace.selection = art.id } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(art.name).lineLimit(1)
                            Text(quality(art)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("Output") {
                LabeledContent("PDF", value: "\(layout.sheets.count) \(layout.sheets.count == 1 ? "page" : "pages")")
                LabeledContent("Crop marks", value: "\(MarksPreset.of(project.marks).label), \(Units.trimmed(project.marks.weight, digits: 2)) pt")
                LabeledContent("Messages", value: messages.isEmpty ? "None" : "\(messages.count)")
            }
        }
        .formStyle(.grouped)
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

    var body: some View {
        let art = project.artwork[index]
        let placed = layout.sheets.flatMap(\.items).filter { $0.artwork == art.id }.count
        Form {
            Section {
                TextField("Name", text: $project.artwork[index].name)
                LabeledContent("File", value: fileDescription(art))
                LabeledContent("On the sheets", value: "\(placed) \(placed == 1 ? "copy" : "copies")")
            }
            Section("This artwork") {
                Picker("Fit", selection: $project.artwork[index].fit) {
                    Text("Cover").tag(Project.Fit.cover)
                    Text("Contain").tag(Project.Fit.contain)
                }
                .pickerStyle(.segmented)
                Toggle("Own size and bleed", isOn: ownSettings)
                if let o = project.artwork[index].override {
                    LengthField(title: "Width", mm: overrideBinding(\.w, default: o.w), range: 1...5000)
                    LengthField(title: "Height", mm: overrideBinding(\.h, default: o.h), range: 1...5000)
                    LengthField(title: "Bleed", mm: overrideBinding(\.bleed, default: o.bleed), range: 0...100)
                    Stepper(value: qty, in: 0...5000) {
                        LabeledContent("Copies", value: o.qty == 0 ? "Fill" : "\(o.qty)")
                    }
                } else {
                    Text("Uses the shared size and bleed from the bar.").font(.callout).foregroundStyle(.secondary)
                    Toggle("Own number of copies", isOn: ownCount(placed))
                    if let c = project.artwork[index].copies {
                        Stepper(value: copies, in: 0...5000) {
                            LabeledContent("Copies", value: "\(c)")
                        }
                    }
                }
            }
            Section {
                Button("Replace File…") { replace(art.id) }
                Button("Remove from Project", role: .destructive) {
                    workspace.selection = nil
                    project.artwork.remove(at: index)
                }
            }
        }
        .formStyle(.grouped)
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
