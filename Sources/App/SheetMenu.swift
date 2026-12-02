// The Sheet menu (mock artboard 3): orientation, favourite sizes first, the user's
// own sizes, every size one level down under "All sizes", then a custom size and a
// way to edit sizes in Settings.

import SwiftUI

struct SheetMenu: View {
    @Binding var project: Project
    @Binding var whole: Project
    var workspace: Workspace
    @State private var presets = Presets(user: PresetsFile())
    @State private var showAll = false
    @State private var customOpen = false
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsView.tabKey) private var settingsTab = SettingsView.Tab.general.rawValue

    var body: some View {
        let list = presets.listSheets()
        let favourites = list.filter(\.favourite)
        let mine = list.filter { $0.custom && !$0.favourite }
        UnitsReader { units in
            VStack(alignment: .leading, spacing: 0) {
                // Same control as "Fixed size / Number per sheet" in the Size popover:
                // full width, regular size, no label (VoiceOver reads "Orientation").
                Picker("Orientation", selection: $project.sheet.orientation) {
                    Label("Portrait", systemImage: "rectangle.portrait").tag(Project.Orientation.portrait)
                    Label("Landscape", systemImage: "rectangle").tag(Project.Orientation.landscape)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 6).padding(.vertical, 6)
                MenuSeparator()
                if !favourites.isEmpty {
                    MenuHeader("Favourites")
                    ForEach(favourites, id: \.preset.name) { row($0.preset, favourite: true, units: units) }
                    MenuSeparator()
                }
                if !mine.isEmpty {
                    MenuHeader("My sizes")
                    ForEach(mine, id: \.preset.name) { row($0.preset, favourite: false, units: units) }
                    MenuSeparator()
                }
                MenuRow(action: { showAll.toggle() }, open: showAll, expanded: showAll) {
                    MenuCheck(on: false)
                    Text("All sizes")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).menuDim()
                }
                .popover(isPresented: $showAll, arrowEdge: .trailing) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(groups(list).enumerated()), id: \.offset) { i, g in
                                if i > 0 { MenuSeparator() }
                                MenuHeader(g.title)
                                ForEach(g.items, id: \.preset.name) { row($0.preset, favourite: $0.favourite, units: units) }
                            }
                        }
                        .padding(5)
                    }
                    .frame(width: 270)
                    .frame(maxHeight: 560)
                    .fixedSize(horizontal: false, vertical: true)
                    .popoverSurface()
                }
                .accessibilityHint("Shows every sheet size")
                MenuSeparator()
                MenuRow(action: { customOpen.toggle() }, open: customOpen, expanded: customOpen) {
                    MenuCheck(on: project.sheet.size.preset == nil)
                    Text("Add custom size…")
                    Spacer()
                    if project.sheet.size.preset == nil {
                        Text(dims(project.sheet.size.w, project.sheet.size.h, units)).menuDim()
                    }
                }
                if customOpen {
                    CustomSheetSize(project: $project, presets: $presets)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                }
                MenuRow(action: {
                    settingsTab = SettingsView.Tab.sizes.rawValue
                    openSettings()
                }) {
                    MenuCheck(on: false)
                    Text("Edit sizes…")
                }
                MenuSeparator()
                MenuHeader("Pages")
                ForEach(PagesChoice.allCases) { choice in
                    MenuRow(action: { choose(choice) }, selected: whole.pagesChoice == choice) {
                        MenuCheck(on: whole.pagesChoice == choice)
                        Text(choice.title)
                    }
                }
            }
            .font(.system(size: 13))
            .padding(5)
        }
        .onAppear {
            presets = PresetsStore.loadSeeded()
            if workspace.openCustomSize { customOpen = true; workspace.openCustomSize = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsChanged)) { _ in presets = PresetsStore.loadSeeded() }
    }

    /// "210 × 297": the unit is the one chosen in Settings, so the menu leaves it out
    /// (VoiceOver reads it).
    private func dims(_ w: Double, _ h: Double, _ units: Units) -> String {
        "\(units.format(w, withUnit: false)) × \(units.format(h, withUnit: false))"
    }

    private func row(_ p: SheetPreset, favourite: Bool, units: Units) -> some View {
        let current = isCurrent(p)
        let toggle = {
            try? presets.setFavourite(.sheet, p.name, !favourite)
            try? PresetsStore.save(presets)
        }
        // The star is its own button beside the row (not inside it), so VoiceOver and the
        // keyboard reach it; the row also offers it as an action.
        return HStack(spacing: 2) {
            MenuRow(action: { project.sheet.size = .init(w: p.w, h: p.h, preset: p.name) }, selected: current) {
                MenuCheck(on: current)
                Text(p.name).lineLimit(1)
                Spacer(minLength: 8)
                Text(dims(p.w, p.h, units)).font(.system(size: 12)).monospacedDigit().lineLimit(1).menuDim()
            }
            .accessibilityLabel("\(p.name), \(units.format(p.w, p.h))")
            .accessibilityAction(named: favourite ? "Remove from favourites" : "Add to favourites") { toggle() }
            Button(action: toggle) {
                Image(systemName: favourite ? "star.fill" : "star")
                    .font(.system(size: 11))
                    .foregroundStyle(favourite ? AnyShapeStyle(Color.favouriteStar) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(favourite ? "Remove from favourites" : "Add to favourites")
            .accessibilityLabel(favourite ? "Remove \(p.name) from favourites" : "Add \(p.name) to favourites")
        }
    }

    private typealias Entry = (preset: SheetPreset, custom: Bool, favourite: Bool)

    /// "All sizes" by group, in the built-in order; the user's own sizes last.
    private func groups(_ list: [Entry]) -> [(title: String, items: [Entry])] {
        let order: [(SheetPreset.Group?, String)] = [(.paper, "Paper"), (.photo, "Photo"), (.large, "Large and print shop")]
        // Favourites come first in `list`; here every size stays in its own group.
        let builtinOrder = Dictionary(BuiltinPresets.sheets.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [(String, [Entry])] = order.map { g, title in
            (title, list.filter { !$0.custom && $0.preset.group == g }
                .sorted { (builtinOrder[$0.preset.name] ?? 0) < (builtinOrder[$1.preset.name] ?? 0) })
        }
        out.append(("My sizes", list.filter(\.custom)))
        return out.filter { !$0.1.isEmpty }.map { (title: $0.0, items: $0.1) }
    }

    /// Pages (advanced): one layout, another size on more pages, or each artwork on its own.
    private func choose(_ choice: PagesChoice) {
        switch choice {
        case .one:
            whole.useOneLayout()
        case .sizes:
            workspace.wantedGroup = whole.addSizeGroup()
        case .perArtwork:
            let infos = Dictionary(whole.artwork.compactMap { a in workspace.info(a).map { (a.id, $0) } }, uniquingKeysWith: { x, _ in x })
            whole.usePagesPerArtwork(infos: infos)
            workspace.sheetIndex = 0
        }
    }

    private func isCurrent(_ p: SheetPreset) -> Bool {
        let s = project.sheet.size
        return abs(min(s.w, s.h) - min(p.w, p.h)) < 0.01 && abs(max(s.w, s.h) - max(p.w, p.h)) < 0.01
    }
}

/// Width, height and an optional name to keep the size.
private struct CustomSheetSize: View {
    @Binding var project: Project
    @Binding var presets: Presets
    @State private var name = ""
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SizeField(w: side(\.w), h: side(\.h))
            HStack {
                TextField("Name to keep it", text: $name)
                Button("Save") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    let s = project.sheet.size
                    if (try? presets.add(sheet: .init(name: n, w: s.w, h: s.h))) != nil {
                        try? presets.setFavourite(.sheet, n, true)
                        try? PresetsStore.save(presets)
                        project.sheet.size.preset = n
                        name = ""
                        saved = true
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if saved {
                Text("Saved to your favourites.").font(.caption).foregroundStyle(.secondary)
                    .onAppear { AccessibilityNotification.Announcement("Saved to your favourites").post() }
            }
        }
    }

    private func side(_ key: WritableKeyPath<Project.Size, Double>) -> Binding<Double> {
        Binding(get: { project.sheet.size[keyPath: key] }, set: {
            project.sheet.size[keyPath: key] = $0
            project.sheet.size.preset = nil
        })
    }
}

// MARK: - Menu-style rows

/// A row like a macOS menu item: accent fill and white text on hover or keyboard focus
/// (no focus ring, which a popover's rounded corners would cut).
struct MenuRow<Content: View>: View {
    var action: () -> Void
    var selected = false
    /// Its submenu or section is open.
    var open = false
    /// For rows that open something: VoiceOver says expanded or collapsed.
    var expanded: Bool? = nil
    @ViewBuilder var content: () -> Content
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let lit = hovering || focused || open
        Button(action: action) {
            HStack(spacing: 6) { content() }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .padding(.vertical, 1)
                // The system's selection colours keep contrast with any accent colour.
                .foregroundStyle(lit ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.primary))
                .environment(\.menuRowLit, lit)
                .background(lit ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focused)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(expanded.map { $0 ? "expanded" : "collapsed" } ?? "")
    }
}

extension Color {
    /// The favourite star: orange in dark mode, a darker amber in light mode (contrast ≥ 3:1).
    static let favouriteStar = Color(nsColor: NSColor(name: "favouriteStar") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemOrange : NSColor(srgbRed: 0.72, green: 0.40, blue: 0.0, alpha: 1)
    })
}

private struct MenuRowLitKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var menuRowLit: Bool {
        get { self[MenuRowLitKey.self] }
        set { self[MenuRowLitKey.self] = newValue }
    }
}

/// Secondary text in a menu row; white when the row is lit.
private struct MenuDim: ViewModifier {
    @Environment(\.menuRowLit) private var lit
    func body(content: Content) -> some View {
        content.foregroundStyle(lit ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor).opacity(0.85)) : AnyShapeStyle(.secondary))
    }
}
extension View {
    func menuDim() -> some View { modifier(MenuDim()) }
}

/// The checkmark column, kept even when empty so names line up.
struct MenuCheck: View {
    let on: Bool
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
            .opacity(on ? 1 : 0).frame(width: 12).accessibilityHidden(true)
    }
}

struct MenuHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

struct MenuSeparator: View {
    var body: some View { Divider().padding(.vertical, 5).padding(.horizontal, 6) }
}

/// An artwork thumbnail for lists (decorative: the name next to it is read instead).
struct ArtworkThumb: View {
    let image: CGImage?
    var height: CGFloat = 22
    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "questionmark.square.dashed").foregroundStyle(.secondary)
            }
        }
        .frame(width: height * 1.6, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}

// MARK: - Default favourites

extension PresetsStore {
    /// The user's sizes; on first use (no favourites ever set) a few common sheet sizes
    /// for the region are starred and saved, so the menu doesn't open empty. Removing
    /// them all later leaves an empty list, not the defaults again.
    static func loadSeeded() -> Presets {
        // An unreadable store is left alone (never overwritten); lists use built-ins.
        guard var presets = try? load() else { return Presets(user: PresetsFile()) }
        // First use of layouts (§11 item 8): what new projects started with becomes `Default`.
        if presets.user.layouts == nil && presets.user.defaultLayout == nil {
            presets.user.layouts = []
            if (try? presets.saveLayout(.init(name: "Default", layout: LayoutSettings(AppDefaults.legacyDefaults())))) != nil {
                presets.user.defaultLayout = "Default"
            }
            try? save(presets)
        }
        guard presets.user.favourites == nil else { return presets }
        let names = Locale.current.measurementSystem == .us
            ? ["US Letter", "US Legal", "Tabloid 11×17″"]
            : ["A4", "A5", "A3"]
        for n in names where presets.sheet(named: n) != nil { try? presets.setFavourite(.sheet, n, true) }
        if presets.user.favourites == nil { presets.user.favourites = PresetsFile.Hidden() }
        try? save(presets)
        return presets
    }
}
