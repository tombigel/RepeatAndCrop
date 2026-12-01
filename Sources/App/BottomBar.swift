// The floating bottom bar (UX direction tiers 1 and 2): icon buttons, each opening
// its settings in a popover.

import SwiftUI

enum BarItem: String, Identifiable, CaseIterable {
    case sheet, size, spacing, bleed, marks
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .sheet: return "doc"
        case .size: return "square.grid.2x2"
        case .spacing: return "arrow.left.and.right"
        case .bleed: return "square.dashed"
        case .marks: return "crop"
        }
    }
}

struct BottomBar: View {
    @Binding var project: Project
    @Binding var open: BarItem?

    var body: some View {
        UnitsReader { units in
            HStack(spacing: 4) {
                button(.sheet, label: "Sheet", value: sheetValue(units))
                Divider().frame(height: 22).padding(.horizontal, 4)
                button(.size, label: "Size and count", value: SizePhrase.describe(project, units: units))
                button(.spacing, label: "Spacing", value: "gap \(units.format(project.spacing.gapX))")
                button(.bleed, label: "Bleed", value: units.format(project.grid.bleed))
                Divider().frame(height: 22).padding(.horizontal, 4)
                button(.marks, label: "Crop marks", value: MarksPreset.of(project.marks).label)
            }
            .padding(6)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Layout")
        }
    }

    private func sheetValue(_ units: Units) -> String {
        let name = project.sheet.size.preset ?? units.format(project.sheet.size.w, project.sheet.size.h)
        return "\(name) \(project.sheet.orientation.rawValue)"
    }

    private func button(_ item: BarItem, label: String, value: String) -> some View {
        let isOpen = Binding(get: { open == item }, set: { open = $0 ? item : nil })
        return Button { open = open == item ? nil : item } label: {
            Image(systemName: item.symbol)
                .font(.system(size: 15))
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(open == item ? Color.accentColor : Color.primary)
        .background(open == item ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .help("\(label): \(value)")
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .popover(isPresented: isOpen, arrowEdge: .top) {
            popover(item).frame(width: 320)
        }
    }

    @ViewBuilder private func popover(_ item: BarItem) -> some View {
        switch item {
        case .sheet: SheetPopover(project: $project)
        case .size: SizePopover(project: $project)
        case .spacing: SpacingPopover(project: $project)
        case .bleed: BleedPopover(project: $project)
        case .marks: MarksPopover(project: $project)
        }
    }
}

// MARK: - Popovers

struct SheetPopover: View {
    @Binding var project: Project
    @State private var presets = Presets(user: PresetsFile())
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        let list = presets.listSheets()
        UnitsReader { units in
            Form {
                Picker("Orientation", selection: $project.sheet.orientation) {
                    Text("Portrait").tag(Project.Orientation.portrait)
                    Text("Landscape").tag(Project.Orientation.landscape)
                }
                .pickerStyle(.segmented)
                let favourites = list.filter(\.favourite)
                if !favourites.isEmpty {
                    Section("Favourites") {
                        ForEach(favourites, id: \.preset.name) { row($0.preset, favourite: true, custom: $0.custom, units: units) }
                    }
                }
                Section(favourites.isEmpty ? "Sizes" : "All sizes") {
                    ForEach(list.filter { !$0.favourite }, id: \.preset.name) { row($0.preset, favourite: false, custom: $0.custom, units: units) }
                }
                Section("Custom") {
                    LengthField(title: "Width", mm: custom(\.w), range: 1...5000)
                    LengthField(title: "Height", mm: custom(\.h), range: 1...5000)
                    Button("Save as a Size…") { newName = ""; naming = true }
                }
                LengthField(title: "Margin", mm: $project.sheet.margin, range: 0...1000)
            }
            .formStyle(.grouped)
            .frame(height: 560)
        }
        .onAppear { presets = (try? PresetsStore.load()) ?? Presets(user: PresetsFile()) }
        .alert("Save this size", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") { saveCustom() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It joins your sizes and becomes a favourite.")
        }
    }

    private func row(_ p: SheetPreset, favourite: Bool, custom: Bool, units: Units) -> some View {
        HStack {
            Button { choose(p) } label: {
                HStack {
                    Image(systemName: "checkmark").opacity(isCurrent(p) ? 1 : 0).accessibilityHidden(true)
                    Text(p.name)
                    Spacer()
                    Text(units.format(p.w, p.h)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCurrent(p) ? .isSelected : [])
            Button { toggleFavourite(p.name, !favourite) } label: {
                Image(systemName: favourite ? "star.fill" : "star").foregroundStyle(favourite ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(favourite ? "Remove \(p.name) from favourites" : "Add \(p.name) to favourites")
            .help(favourite ? "Remove from favourites" : "Add to favourites")
        }
    }

    private func isCurrent(_ p: SheetPreset) -> Bool {
        let s = project.sheet.size
        return abs(min(s.w, s.h) - min(p.w, p.h)) < 0.01 && abs(max(s.w, s.h) - max(p.w, p.h)) < 0.01
    }

    private func choose(_ p: SheetPreset) {
        project.sheet.size = .init(w: p.w, h: p.h, preset: p.name)
    }

    private func toggleFavourite(_ name: String, _ on: Bool) {
        try? presets.setFavourite(.sheet, name, on)
        try? PresetsStore.save(presets)
    }

    private func saveCustom() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let s = project.sheet.size
        do {
            try presets.add(sheet: .init(name: name, w: s.w, h: s.h))
            try presets.setFavourite(.sheet, name, true)
            try PresetsStore.save(presets)
            project.sheet.size.preset = name
        } catch {}
    }

    private func custom(_ key: WritableKeyPath<Project.Size, Double>) -> Binding<Double> {
        Binding(get: { project.sheet.size[keyPath: key] }, set: {
            project.sheet.size[keyPath: key] = $0
            project.sheet.size.preset = nil
        })
    }
}

struct SpacingPopover: View {
    @Binding var project: Project
    var body: some View {
        Form {
            LengthField(title: "Gap across", mm: $project.spacing.gapX, range: 0...1000)
            LengthField(title: "Gap down", mm: $project.spacing.gapY, range: 0...1000)
            LengthField(title: "Margin", mm: $project.sheet.margin, range: 0...1000)
            Toggle("Centre on the sheet", isOn: $project.spacing.center)
            Toggle("Background colour", isOn: hasBackground)
            if project.sheet.background != nil {
                ColorPicker("Colour", selection: background, supportsOpacity: false)
            }
        }
        .formStyle(.grouped)
        .frame(height: project.sheet.background == nil ? 260 : 300)
    }

    private var hasBackground: Binding<Bool> {
        Binding(get: { project.sheet.background != nil }, set: { project.sheet.background = $0 ? (project.sheet.background ?? "#FFFFFF") : nil })
    }

    private var background: Binding<Color> {
        Binding(get: { Color(hex: project.sheet.background ?? "#FFFFFF") }, set: { project.sheet.background = $0.hex })
    }
}

struct BleedPopover: View {
    @Binding var project: Project
    var body: some View {
        Form {
            LengthField(title: "Bleed", mm: $project.grid.bleed, range: 0...100)
            Picker("Bleed is", selection: $project.grid.bleedModel) {
                Text("Added around the size").tag(Project.BleedModel.around)
                Text("Inside the size").tag(Project.BleedModel.inside)
            }
            .pickerStyle(.radioGroup)
        }
        .formStyle(.grouped)
        .frame(height: 170)
    }
}

enum MarksPreset: String, CaseIterable, Identifiable {
    case none, guillotine, everyCard, crosses, guillotineCrosses, custom
    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .guillotine: return "Guillotine"
        case .everyCard: return "Every card"
        case .crosses: return "Crosses only"
        case .guillotineCrosses: return "Guillotine and crosses"
        case .custom: return "Custom"
        }
    }

    static func of(_ m: Project.Marks) -> MarksPreset {
        switch (m.outer.enabled, m.outer.style, m.inner.enabled) {
        case (false, _, false): return .none
        case (true, .edge, false): return .guillotine
        case (true, .item, false): return .everyCard
        case (false, _, true): return .crosses
        case (true, .edge, true): return .guillotineCrosses
        default: return .custom
        }
    }

    func apply(to m: inout Project.Marks) {
        switch self {
        case .none: m.outer.enabled = false; m.inner.enabled = false
        case .guillotine: m.outer.enabled = true; m.outer.style = .edge; m.inner.enabled = false
        case .everyCard: m.outer.enabled = true; m.outer.style = .item; m.inner.enabled = false
        case .crosses: m.outer.enabled = false; m.inner.enabled = true
        case .guillotineCrosses: m.outer.enabled = true; m.outer.style = .edge; m.inner.enabled = true
        case .custom: break
        }
    }
}

struct MarksPopover: View {
    @Binding var project: Project

    var body: some View {
        Form {
            Picker("Style", selection: preset) {
                ForEach(MarksPreset.allCases.filter { $0 != .custom || MarksPreset.of(project.marks) == .custom }) {
                    Text($0.label).tag($0)
                }
            }
            if project.marks.outer.enabled {
                LengthField(title: "Offset", mm: $project.marks.outer.offset, range: 0...100)
                LengthField(title: "Length", mm: $project.marks.outer.length, range: 0.1...100)
            }
            if project.marks.inner.enabled {
                LengthField(title: "Cross size", mm: $project.marks.inner.size, range: 0.1...100)
            }
            NumberField(title: "Weight", value: $project.marks.weight, suffix: "pt", range: 0.05...10)
            ColorPicker("Colour", selection: color, supportsOpacity: false)
            Toggle("White outline", isOn: $project.marks.outline)
        }
        .formStyle(.grouped)
        .frame(height: 330)
    }

    private var preset: Binding<MarksPreset> {
        Binding(get: { MarksPreset.of(project.marks) }, set: { $0.apply(to: &project.marks) })
    }

    private var color: Binding<Color> {
        Binding(get: { Color(hex: project.marks.color) }, set: { project.marks.color = $0.hex })
    }
}
