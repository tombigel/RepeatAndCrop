// The floating bottom bar (UX direction tiers 1 and 2): icon buttons, each opening
// its settings in a popover.

import SwiftUI

enum BarItem: String, Identifiable, CaseIterable {
    case sheet, size, spacing, marks
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .sheet: return "doc"
        case .size: return "square.grid.2x2"
        case .spacing: return "arrow.left.and.right"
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
                button(.spacing, label: "Bleed and spacing",
                       value: "bleed \(units.format(project.grid.bleed)), gap \(units.format(project.spacing.gapX))")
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
            popover(item).frame(width: item == .sheet ? 300 : 360).popoverSurface()
        }
    }

    @ViewBuilder private func popover(_ item: BarItem) -> some View {
        switch item {
        case .sheet: SheetMenu(project: $project)
        case .size: SizePopover(project: $project)
        case .spacing: SpacingPopover(project: $project)
        case .marks: MarksPopover(project: $project)
        }
    }
}

// MARK: - Popovers

/// Bleed and spacing: everything about the room around each item and on the sheet.
struct SpacingPopover: View {
    @Binding var project: Project
    var body: some View {
        Form {
            Section("Bleed") {
                LengthField(title: "Bleed", mm: $project.grid.bleed, range: 0...100)
                Toggle("Size already includes the bleed", isOn: bleedInside)
                Text(project.grid.bleedModel == .inside
                     ? "The cut card is smaller than the size by the bleed on each side."
                     : "The bleed is added outside, so the cut card is the size you set.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Gaps") {
                LengthField(title: "Across", mm: $project.spacing.gapX, range: 0...1000)
                LengthField(title: "Down", mm: $project.spacing.gapY, range: 0...1000)
            }
            Section("Sheet") {
                LengthField(title: "Margin", mm: $project.sheet.margin, range: 0...1000)
                Toggle("Centre on the sheet", isOn: $project.spacing.center)
                Toggle("Background colour", isOn: hasBackground)
                if project.sheet.background != nil {
                    ColorPicker("Colour", selection: background, supportsOpacity: false)
                }
            }
        }
        .popoverForm()
    }

    private var bleedInside: Binding<Bool> {
        Binding(get: { project.grid.bleedModel == .inside }, set: { project.grid.bleedModel = $0 ? .inside : .around })
    }

    private var hasBackground: Binding<Bool> {
        Binding(get: { project.sheet.background != nil }, set: { project.sheet.background = $0 ? (project.sheet.background ?? "#FFFFFF") : nil })
    }

    private var background: Binding<Color> {
        Binding(get: { Color(hex: project.sheet.background ?? "#FFFFFF") }, set: { project.sheet.background = $0.hex })
    }
}

enum MarksPreset: String, CaseIterable, Identifiable {
    case none, guillotine, everyCard, crosses, guillotineCrosses, everyCardCrosses, custom
    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .guillotine: return "Guillotine"
        case .everyCard: return "Every card"
        case .crosses: return "Crosses only"
        case .guillotineCrosses: return "Guillotine and crosses"
        case .everyCardCrosses: return "Every card and crosses"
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
        case (true, .item, true): return .everyCardCrosses
        }
    }

    func apply(to m: inout Project.Marks) {
        switch self {
        case .none: m.outer.enabled = false; m.inner.enabled = false
        case .guillotine: m.outer.enabled = true; m.outer.style = .edge; m.inner.enabled = false
        case .everyCard: m.outer.enabled = true; m.outer.style = .item; m.inner.enabled = false
        case .crosses: m.outer.enabled = false; m.inner.enabled = true
        case .guillotineCrosses: m.outer.enabled = true; m.outer.style = .edge; m.inner.enabled = true
        case .everyCardCrosses: m.outer.enabled = true; m.outer.style = .item; m.inner.enabled = true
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
            NumberField(title: "Weight", value: $project.marks.weight, suffix: "pt", range: 0.05...10, step: 0.05)
            Toggle("Automatic colour (black or white)", isOn: autoColor)
            if project.marks.color != "auto" {
                ColorPicker("Colour", selection: color, supportsOpacity: false)
            }
            Toggle("White outline", isOn: $project.marks.outline)
        }
        .popoverForm()
    }

    private var preset: Binding<MarksPreset> {
        Binding(get: { MarksPreset.of(project.marks) }, set: { $0.apply(to: &project.marks) })
    }

    private var autoColor: Binding<Bool> {
        Binding(get: { project.marks.color == "auto" }, set: { project.marks.color = $0 ? "auto" : "#000000" })
    }

    private var color: Binding<Color> {
        Binding(get: { Color(hex: project.marks.color) }, set: { project.marks.color = $0.hex })
    }
}

extension View {
    /// The look every settings popover shares: a grouped form as tall as its content.
    func popoverForm() -> some View {
        formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
    }
}
