// The floating layout bar (UX direction tiers 1 and 2): icon buttons that open one
// shared panel. The panel stays open while you work on the sheet; once it is open,
// pointing at another icon switches to it, as in a menu bar. The bar sits along the
// bottom or down the left side (Settings ▸ General ▸ Project window).

import AppKit
import SwiftUI

enum BarItem: String, Identifiable, CaseIterable {
    case sheet, size, spacing, marks
    var id: String { rawValue }

    var popoverWidth: CGFloat {
        switch self {
        case .sheet: return 240
        case .size: return 330
        case .spacing, .marks: return 290
        }
    }

    /// Ends typing in a text field first, so its value is kept, then runs `body`.
    /// (The fields read typed text when they lose focus, which has to happen while
    /// they are still on screen.)
    @MainActor static func endEditing(then body: @escaping @MainActor () -> Void) {
        if let window = NSApp.keyWindow, window.firstResponder is NSText {
            window.makeFirstResponder(nil)
            DispatchQueue.main.async { body() }
        } else {
            body()
        }
    }
}

/// Where the layout bar sits.
enum BarPosition: String, CaseIterable, Identifiable {
    case bottom, left
    var id: String { rawValue }
    static let storageKey = "barPosition"

    var label: String { self == .bottom ? "Bottom" : "Left side" }

    static var current: BarPosition {
        BarPosition(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .bottom
    }
}

/// The bar's buttons, by item, so the panel can point at the open one.
private struct BarButtonAnchors: PreferenceKey {
    static let defaultValue: [BarItem: Anchor<CGRect>] = [:]
    static func reduce(value: inout [BarItem: Anchor<CGRect>], nextValue: () -> [BarItem: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

struct BottomBar: View {
    /// The project as the shown sheet's page group sees it.
    @Binding var project: Project
    /// The whole project, for page group changes.
    @Binding var whole: Project
    @Binding var open: BarItem?
    @Bindable var workspace: Workspace
    @AppStorage(BarPosition.storageKey) private var positionRaw = BarPosition.bottom.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// From the window edge to the bar.
    static let edgeInset: CGFloat = 18
    /// The bar's padding around its buttons.
    private static let barPadding: CGFloat = 6
    /// The panel's pointer, and the space between it and the bar.
    private static let caret = CGSize(width: 18, height: 8)
    private static let caretGap: CGFloat = 4
    /// The panel keeps this far from the window edges.
    private static let margin: CGFloat = 8
    private var vertical: Bool { BarPosition(rawValue: positionRaw) == .left }

    var body: some View {
        UnitsReader { units in
            bar(units)
                .padding(vertical ? .leading : .bottom, Self.edgeInset)
                // Fills the canvas so the panel can be placed anywhere in it; the empty
                // parts take no clicks.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: vertical ? .leading : .bottom)
                .overlayPreferenceValue(BarButtonAnchors.self) { anchors in
                    GeometryReader { proxy in
                        if let item = open, let anchor = anchors[item] {
                            panel(item, button: proxy[anchor], in: proxy.size)
                        }
                    }
                }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: open)
        .background {
            // Esc closes the panel (only while it is open).
            if open != nil {
                Button("Close Panel") { setOpen(nil) }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    private func bar(_ units: Units) -> some View {
        let stack = vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return stack {
            ToolButtons(workspace: workspace, vertical: vertical)
            Divider().frame(width: vertical ? 22 : nil, height: vertical ? nil : 22)
            button(.sheet, label: "Sheet", value: sheetValue(units))
            button(.size, label: "Size and count", value: SizePhrase.describe(project, units: units))
            button(.spacing, label: "Bleed and spacing",
                   value: "bleed \(units.format(project.grid.bleed)), gap \(units.format(project.spacing.gapX))")
            button(.marks, label: "Crop marks", value: MarksPreset.of(project.marks).label)
        }
        .padding(Self.barPadding)
        .background(Color.floatingSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .floatingBorder(16)
        .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layout")
    }

    private func sheetValue(_ units: Units) -> String {
        let name = project.sheet.size.preset ?? units.format(project.sheet.size.w, project.sheet.size.h)
        return "\(name) \(project.sheet.orientation.rawValue)"
    }

    private func setOpen(_ item: BarItem?) {
        guard item != open else { return }
        BarItem.endEditing { open = item }
    }

    private func button(_ item: BarItem, label: String, value: String) -> some View {
        Button { setOpen(open == item ? nil : item) } label: {
            BarIcon(item: item)
                .frame(width: 18, height: 18)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(RingedPlainButtonStyle(cornerRadius: 10))
        .focusEffectDisabled()
        .foregroundStyle(open == item ? Color.accentColor : Color.primary)
        .background(open == item ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
        // With the panel open, pointing at another icon switches to it (as in a menu bar).
        .onHover { inside in if inside, open != nil, open != item { setOpen(item) } }
        .toolTip("\(label): \(value)")
        .accessibilityLabel(label)
        .accessibilityValue(open == item ? "\(value), open" : value)
        .anchorPreference(key: BarButtonAnchors.self, value: .bounds) { [item: $0] }
    }

    // MARK: The panel

    /// The open panel and its pointer, placed by the open button: above it with the bar
    /// along the bottom, to its right with the bar on the left. The panel keeps inside
    /// the canvas; the pointer stays on the button.
    private func panel(_ item: BarItem, button: CGRect, in size: CGSize) -> some View {
        let reach = Self.barPadding + Self.caretGap
        let caret = Self.caret
        // The pointer's box (before it is turned for the left side).
        let caretFrame = vertical
            ? CGRect(x: button.maxX + reach, y: button.midY - caret.width / 2, width: caret.height, height: caret.width)
            : CGRect(x: button.midX - caret.width / 2, y: button.minY - reach - caret.height, width: caret.width, height: caret.height)
        let m = Self.margin
        func clamp(_ v: CGFloat, _ length: CGFloat, _ room: CGFloat) -> CGFloat { max(m, min(v, room - length - m)) }

        return ZStack(alignment: .topLeading) {
            // Pins the alignment line to the canvas corner, so the guides below are
            // canvas positions. (It draws nothing and takes no clicks.)
            Color.clear.frame(width: size.width, height: size.height)
            panelBody(item)
                .alignmentGuide(.leading) { d in
                    // The pointer overlaps the panel's border by a point, hiding it there.
                    -(vertical ? caretFrame.maxX - 1 : clamp(button.midX - d.width / 2, d.width, size.width))
                }
                .alignmentGuide(.top) { d in
                    -(vertical ? clamp(button.midY - d.height / 2, d.height, size.height) : caretFrame.minY + 1 - d.height)
                }
            PanelCaret(edge: vertical ? .leading : .bottom)
                .frame(width: caretFrame.width, height: caretFrame.height)
                .alignmentGuide(.leading) { _ in -caretFrame.minX }
                .alignmentGuide(.top) { _ in -caretFrame.minY }
                .allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .transition(.opacity)
    }

    private func panelBody(_ item: BarItem) -> some View {
        // As narrow as each one's controls allow (long notes wrap instead of widening it).
        Group {
            if item == .sheet {
                content(item).frame(minWidth: 220).fixedSize(horizontal: true, vertical: false)
            } else {
                content(item).frame(width: item.popoverWidth)
            }
        }
        .background { PanelBackground() }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .floatingBorder(12)
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panelTitle(item))
    }

    private func panelTitle(_ item: BarItem) -> String {
        switch item {
        case .sheet: return "Sheet"
        case .size: return "Size and count"
        case .spacing: return "Bleed and spacing"
        case .marks: return "Crop marks"
        }
    }

    @ViewBuilder private func content(_ item: BarItem) -> some View {
        switch item {
        case .sheet: SheetMenu(project: $project, whole: $whole, workspace: workspace)
        case .size: SizePopover(project: $project, firstArtwork: project.artwork.first.flatMap { a in workspace.info(a)?.turned(for: a) },
                                fitMatters: project.artwork.isEmpty || project.artwork.contains { ArtworkShape.fitMatters($0, in: project, info: workspace.info($0)) })
        case .spacing: SpacingPopover(project: $project)
        case .marks: MarksPopover(project: $project)
        }
    }
}

/// The panel's pointer: a small triangle in the panel's color, pointing at the button
/// (down for the bottom bar, left for the side bar), with the border on its two sides.
private struct PanelCaret: View {
    let edge: Edge
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        PanelBackground()
            .clipShape(CaretShape(edge: edge))
            .overlay(CaretShape(edge: edge, open: true)
                .stroke(contrast == .increased ? AnyShapeStyle(Color.primary.opacity(0.6)) : AnyShapeStyle(.separator),
                        lineWidth: contrast == .increased ? 1 : 0.5))
    }
}

/// The panel's background: the system's frosted glass (popover thickness) under a tint
/// of the window color. The sheet under it is always white, which would turn dark mode's
/// glass gray, so dark mode takes more tint. The system makes the glass solid with
/// Reduce Transparency and stronger with Increase Contrast.
private struct PanelBackground: View {
    /// How much of the window color lies over the glass, by mode.
    static let darkTint = 0.65
    static let lightTint = 0.3
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Rectangle().fill(.regularMaterial)
            Color(nsColor: .windowBackgroundColor).opacity(scheme == .dark ? Self.darkTint : Self.lightTint)
        }
    }
}

private struct CaretShape: Shape {
    let edge: Edge
    /// Only the two sides, for the border (the base meets the panel).
    var open = false

    func path(in r: CGRect) -> Path {
        var p = Path()
        let (base1, tip, base2): (CGPoint, CGPoint, CGPoint) = edge == .bottom
            ? (CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.minY))
            : (CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY))
        p.move(to: base1); p.addLine(to: tip); p.addLine(to: base2)
        if !open { p.closeSubpath() }
        return p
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
                Toggle("Size includes bleed", isOn: bleedInside)
                    .help("On: the bleed is taken from the size. Off: it is added around it.")
                Toggle("Keep proportions", isOn: proportional)
                    .help("The longer side gets more bleed and the shorter side less, between half and one and a half times the bleed, so the card keeps its shape.")
                if project.grid.bleedProportional == true {
                    Text("The longer side gets more bleed, so the card keeps its shape.").font(.caption).foregroundStyle(.secondary)
                }
                UnitsReader { units in
                    Text(bleedSummary(units)).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("Gaps") {
                LengthField(title: "Across", mm: $project.spacing.gapX, range: 0...1000)
                LengthField(title: "Down", mm: $project.spacing.gapY, range: 0...1000)
            }
            Section("Sheet") {
                LengthField(title: "Margin", mm: $project.sheet.margin, range: 0...1000)
                Toggle("Center on the sheet", isOn: $project.spacing.center)
                Toggle("Background color", isOn: hasBackground)
                if project.sheet.background != nil {
                    ColorPicker("Color", selection: background, supportsOpacity: false)
                        .accessibilityLabel("Background color")
                }
            }
        }
        .popoverForm()
    }

    private var proportional: Binding<Bool> {
        $project.keepBleedProportions
    }

    /// "The final size will be 79 × 49 mm (85 × 55 mm with bleed)", plus the bleed per
    /// side when it differs, for the shared size.
    private func bleedSummary(_ units: Units) -> String {
        let sheet = SheetGeometry(project)
        let g = SizeSettings(project.grid)
        let s = Resolver.scale(g, printableWidth: sheet.printableWidth, printableHeight: sheet.printableHeight,
                               gapX: project.spacing.gapX, gapY: project.spacing.gapY)
        let (bx, by) = g.bleeds
        let (w, h) = (g.w * s, g.h * s)
        let trim = g.bleedModel == .inside ? (w - 2 * bx, h - 2 * by) : (w, h)
        let box = g.bleedModel == .inside ? (w, h) : (w + 2 * bx, h + 2 * by)
        guard trim.0 > 0, trim.1 > 0 else { return "The bleed is larger than the size: nothing is left to cut." }
        var text = "The final size will be \(units.format(trim.0, trim.1))"
        if g.bleed > 0 { text += " (\(units.format(box.0, box.1)) with bleed)" }
        text += "."
        if g.bleed > 0 && abs(bx - by) > 0.0005 {
            text += " Bleed \(units.format(bx)) left and right, \(units.format(by)) top and bottom."
        }
        return text
    }

    private var bleedInside: Binding<Bool> {
        $project.bleedInside
    }

    private var hasBackground: Binding<Bool> {
        $project.hasBackground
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
        case .guillotine: return "Page edges"
        case .everyCard: return "Around each item"
        case .crosses: return "Crosses over the items"
        case .guillotineCrosses: return "Page edges + crosses"
        case .everyCardCrosses: return "Around each item + crosses"
        case .custom: return "Custom"
        }
    }

    /// The menu adds a hint where the name alone may not say what it's for.
    var menuLabel: String {
        self == .guillotine ? "Page edges (for a guillotine)" : label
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
            Picker("Marks", selection: preset) {
                ForEach(MarksPreset.allCases.filter { $0 != .custom || MarksPreset.of(project.marks) == .custom }) {
                    Text($0.menuLabel).tag($0)
                }
            }
            // Each kind of mark gets its own section, named after it, so it's clear
            // which setting belongs to which.
            if project.marks.outer.enabled {
                Section(project.marks.outer.style == .edge ? "Page edge lines" : "Lines around each item") {
                    LengthField(title: "Distance from the cut", mm: $project.marks.outer.offset, range: 0...100)
                    LengthField(title: "Line length", mm: $project.marks.outer.length, range: 0.1...100)
                }
            }
            if project.marks.inner.enabled {
                Section("Crosses over the items") {
                    LengthField(title: "Cross size", mm: $project.marks.inner.size, range: 0.1...100)
                }
            }
            if project.marks.outer.enabled || project.marks.inner.enabled {
                Section("Look (all marks)") {
                    NumberField(title: "Weight", value: $project.marks.weight, suffix: "pt", range: 0.05...10, step: 0.05)
                    Toggle("Automatic color (black or white)", isOn: autoColor)
                    if project.marks.color != "auto" {
                        ColorPicker("Color", selection: color, supportsOpacity: false)
                            .accessibilityLabel("Mark color")
                    }
                    Toggle("White outline", isOn: $project.marks.outline)
                }
            }
        }
        .popoverForm()
    }

    private var preset: Binding<MarksPreset> {
        Binding(get: { MarksPreset.of(project.marks) }, set: { $0.apply(to: &project.marks) })
    }

    private var autoColor: Binding<Bool> {
        $project.automaticMarkColour
    }

    private var color: Binding<Color> {
        Binding(get: { Color(hex: project.marks.color) }, set: { project.marks.color = $0.hex })
    }
}

extension View {
    /// The look every settings popover shares: a grouped form as tall as its content.
    func popoverForm() -> some View {
        formStyle(.grouped)
            // The panel draws the background (see `PanelBackground`).
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The bottom bar's icons, drawn from the mock (18 × 18, 1.4 stroke).
struct BarIcon: View {
    let item: BarItem

    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 18
            ctx.scaleBy(x: k, y: k)
            let style = StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
            let ink = GraphicsContext.Shading.foreground
            func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> Path {
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
            }
            switch item {
            case .sheet:
                var p = Path()
                p.move(to: CGPoint(x: 4, y: 1.75)); p.addLine(to: CGPoint(x: 11, y: 1.75)); p.addLine(to: CGPoint(x: 14, y: 4.75))
                p.addLine(to: CGPoint(x: 14, y: 16.25)); p.addLine(to: CGPoint(x: 4, y: 16.25)); p.closeSubpath()
                p.move(to: CGPoint(x: 11, y: 1.75)); p.addLine(to: CGPoint(x: 11, y: 4.75)); p.addLine(to: CGPoint(x: 14, y: 4.75))
                ctx.stroke(p, with: ink, style: style)
            case .size:
                for (x, y) in [(2.5, 3.5), (10, 3.5), (2.5, 10.5), (10, 10.5)] {
                    ctx.stroke(rect(x, y, 5.5, 4, 1), with: ink, style: style)
                }
            case .spacing:
                // Bleed and spacing: the artwork box inside its dashed bleed.
                ctx.stroke(rect(5, 5, 8, 8, 1), with: ink, style: style)
                ctx.stroke(rect(2, 2, 14, 14, 2), with: ink, style: StrokeStyle(lineWidth: 1.4, dash: [2, 2]))
            case .marks:
                var p = Path()
                for (x1, y1, x2, y2) in [(5.0, 1.5, 5.0, 5.5), (1.5, 5, 5.5, 5), (13, 1.5, 13, 5.5), (16.5, 5, 12.5, 5),
                                         (5, 16.5, 5, 12.5), (1.5, 13, 5.5, 13), (13, 16.5, 13, 12.5), (16.5, 13, 12.5, 13)] {
                    p.move(to: CGPoint(x: x1, y: y1)); p.addLine(to: CGPoint(x: x2, y: y2))
                }
                ctx.stroke(p, with: ink, style: style)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Bottom right: the sheet pager (with more than one sheet) and the zoom as a
/// percentage of real size, with a menu.
struct ZoomControl: View {
    @Bindable var workspace: Workspace
    let sheets: Int

    var body: some View {
        HStack(spacing: 2) {
            if sheets > 1 {
                let i = min(workspace.sheetIndex, sheets - 1)
                Button { workspace.sheetIndex = i - 1 } label: { Image(systemName: "chevron.left").frame(width: 24, height: 28) }
                    .disabled(i == 0).accessibilityLabel("Previous sheet")
                Text("\(i + 1) / \(sheets)").monospacedDigit().foregroundStyle(.primary.opacity(0.85))
                    .accessibilityLabel("Sheet \(i + 1) of \(sheets)")
                Button { workspace.sheetIndex = i + 1 } label: { Image(systemName: "chevron.right").frame(width: 24, height: 28) }
                    .disabled(i >= sheets - 1).accessibilityLabel("Next sheet")
                Divider().frame(height: 18).padding(.horizontal, 4)
            }
            Menu {
                Button("Zoom In") { workspace.setZoom(workspace.zoom * 1.25) }
                Button("Zoom Out") { workspace.setZoom(workspace.zoom / 1.25) }
                Button("Zoom to Fit") { workspace.setZoom(1) }
                Divider()
                Button("Actual Size") { workspace.setZoomPercent(100) }
                Button("200%") { workspace.setZoomPercent(200) }
            } label: {
                Text("\(workspace.zoomPercent)%").monospacedDigit()
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel("Zoom")
            .accessibilityValue("\(workspace.zoomPercent) percent")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.floatingSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .floatingBorder(14)
        .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
    }
}

extension Color {
    /// Behind the sheet: in dark mode clearly darker than the sidebar and the bars.
    static let canvas = Color(nsColor: NSColor(name: "canvas") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.10, alpha: 1) : .underPageBackgroundColor
    })

    /// The floating bars (bottom bar, zoom): in dark mode lighter than the canvas.
    static let floatingSurface = Color(nsColor: NSColor(name: "floatingSurface") { a in
        // Fully opaque when Reduce Transparency is on.
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        return a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.20, alpha: opaque ? 1 : 0.96) : NSColor(white: 1, alpha: opaque ? 1 : 0.9)
    })
}

/// Select and Hand, as in design tools: select and move items, or drag the zoomed sheet
/// around. (No single-key shortcuts: they would fire while typing in a field.)
struct ToolButtons: View {
    @Bindable var workspace: Workspace
    var vertical = false

    var body: some View {
        (vertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))) {
            tool(.select, symbol: "cursorarrow", filled: "cursorarrow", label: "Select and move")
            tool(.hand, symbol: "hand.raised", filled: "hand.raised.fill", label: "Hand: drag the zoomed sheet")
        }
    }

    private func tool(_ t: Workspace.Tool, symbol: String, filled: String, label: String) -> some View {
        let on = workspace.tool == t
        return Button { workspace.tool = t } label: {
            Image(systemName: on ? filled : symbol)
                .font(.system(size: 15))
                // The system's open-hand pointer has its thumb on the right; the symbol
                // has it on the left. Mirror it so the button and the pointer match.
                .scaleEffect(x: t == .hand ? -1 : 1, y: 1)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(RingedPlainButtonStyle(cornerRadius: 10))
        .focusEffectDisabled()
        .foregroundStyle(on ? Color.accentColor : Color.primary)
        .background(on ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .toolTip(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The border of floating bars: stronger when Increase Contrast is on.
struct FloatingBorder: ViewModifier {
    var cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content.overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(contrast == .increased ? AnyShapeStyle(Color.primary.opacity(0.6)) : AnyShapeStyle(.separator),
                          lineWidth: contrast == .increased ? 1 : 0.5))
    }
}

extension View {
    func floatingBorder(_ cornerRadius: CGFloat) -> some View { modifier(FloatingBorder(cornerRadius: cornerRadius)) }
}
