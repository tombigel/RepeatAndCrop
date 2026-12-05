// Settings (mock artboard 5): General (Units, Artwork, Project window), Layouts, Sizes,
// Sync & Backup (iCloud Drive, Export and Import), Command Line & Agents.

import SwiftUI
import UniformTypeIdentifiers

/// Defaults for new projects and app-wide choices, stored in UserDefaults.
enum AppDefaults {
    static let sheetKey = "defaultSheet"          // "" = from the region
    static let bleedKey = "defaultBleed"
    static let bleedAroundKey = "defaultBleedAround"
    static let marksPresetKey = "defaultMarks"
    static let markWeightKey = "defaultMarkWeight"
    static let markColorKey = "defaultMarkColor"
    static let markOutlineKey = "defaultMarkOutline"
    static let autoBackgroundKey = "autoBackground"
    static let lowDPIKey = "lowDPI"

    static var lowDPI: Double {
        let v = UserDefaults.standard.double(forKey: lowDPIKey)
        return v > 0 ? v : 200
    }

    static var autoBackground: Bool {
        UserDefaults.standard.object(forKey: autoBackgroundKey) as? Bool ?? true
    }

    /// A new project: the default layout (§11 New project).
    static func newProject() -> Project { PresetsStore.loadSeeded().newProject() }

    /// The settings new projects had before layouts, for the first-use `Default` layout.
    static func legacyDefaults() -> Project {
        var p = LayoutCommand.defaultProject(art: [])
        let d = UserDefaults.standard
        let presets = (try? PresetsStore.load()) ?? Presets(user: PresetsFile())
        let name = d.string(forKey: sheetKey) ?? ""
        let region = Locale.current.region?.identifier ?? ""
        let fallback = ["US", "CA", "MX", "PH", "CL", "CO", "VE"].contains(region) ? "US Letter" : "A4"
        if let s = presets.sheet(named: name.isEmpty ? fallback : name) {
            p.sheet.size = .init(w: s.w, h: s.h, preset: s.name)
        }
        p.grid.bleed = d.object(forKey: bleedKey) as? Double ?? 3
        p.grid.bleedModel = (d.object(forKey: bleedAroundKey) as? Bool ?? true) ? .around : .inside
        let marks = MarksPreset(rawValue: d.string(forKey: marksPresetKey) ?? "") ?? .guillotine
        marks.apply(to: &p.marks)
        p.marks.weight = d.object(forKey: markWeightKey) as? Double ?? 0.25
        p.marks.color = d.string(forKey: markColorKey) ?? "#000000"
        p.marks.outline = d.bool(forKey: markOutlineKey)
        return p
    }
}

/// Settings: a sidebar of panes, as in Claude's settings and System Settings.
struct SettingsView: View {
    static let tabKey = "settingsTab"
    enum Tab: String, CaseIterable, Identifiable {
        case general, layouts, sizes, sync, commandLine
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return "General"
            case .layouts: return "Layouts"
            case .sizes: return "Sizes"
            case .sync: return "Sync & Backup"
            case .commandLine: return "Command Line & Agents"
            }
        }
    }
    @AppStorage(tabKey) private var tab = Tab.general.rawValue

    private var selected: Tab { Tab(rawValue: tab) ?? .general }

    var body: some View {
        NavigationSplitView {
            List(Tab.allCases, selection: Binding(get: { selected }, set: { tab = ($0 ?? .general).rawValue })) { t in
                Label { Text(t.title) } icon: { icon(t) }
                    .tag(t)
                    .listItemTint(.monochrome)   // plain icons, as in Help
            }
            // The split view ignores the column width in this fixed-size window; the frame holds it,
            // so "Command Line & Agents" fits.
            .frame(minWidth: 222)
            .navigationSplitViewColumnWidth(min: 222, ideal: 222, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch selected {
                case .general: GeneralSettings()
                case .layouts: LayoutsPane()
                case .sizes: SizesPane()
                case .sync: Form { SettingsFileSection() }.formStyle(.grouped)
                case .commandLine: CommandLinePane()
                }
            }
            .navigationTitle(selected.title)
        }
        .frame(width: 740, height: 560)
    }

    /// System symbols, so they tint and dim together with the window.
    @ViewBuilder private func icon(_ t: Tab) -> some View {
        switch t {
        case .general: Image(systemName: "gearshape")
        case .layouts: Image(systemName: "rectangle.stack")
        case .sizes: Image(systemName: "ruler")
        case .sync: Image(systemName: "icloud")
        case .commandLine: Image(systemName: "terminal")
        }
    }
}

private struct GeneralSettings: View {
    @AppStorage(Units.storageKey) private var unit = LengthUnit.regionDefault.rawValue
    @AppStorage(Units.dpiKey) private var dpi = 300.0
    @AppStorage(SmartField.settingKey) private var smart = true
    @AppStorage(AppDefaults.autoBackgroundKey) private var autoBackground = true
    @AppStorage(AppDefaults.lowDPIKey) private var lowDPI = 200.0
    @AppStorage(BarPosition.storageKey) private var barPosition = BarPosition.bottom.rawValue

    var body: some View {
        Form {
            // By topic: how lengths read, what the app does with artwork, the project window.
            Section("Units") {
                Picker("Show lengths in", selection: $unit) {
                    ForEach(LengthUnit.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                NumberField(title: "Pixels counted at", value: $dpi, suffix: "dpi", range: 1...10000, step: 50, digits: 0)
                Text("Used when lengths show in px. Projects always store millimeters. View ▸ Switch Units (⌃⌘U) goes to the next unit.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Artwork") {
                Toggle("Match background to artwork edges", isOn: $autoBackground)
                Text("When every artwork has one solid edge color, the gaps are filled with it. You'll get a notification and can undo.")
                    .font(.callout).foregroundStyle(.secondary)
                NumberField(title: "Warn when artwork is below", value: $lowDPI, suffix: "dpi", range: 50...1200, step: 10, digits: 0)
                Text("Artwork that prints below this may look soft; 300 dpi is ideal.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Project window") {
                Picker("Layout bar", selection: $barPosition) {
                    ForEach(BarPosition.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Text("Where the bar with Sheet, Size, Bleed and Marks sits in project windows.")
                    .font(.callout).foregroundStyle(.secondary)
                if SmartField.isAvailable {
                    Toggle(isOn: $smart) {
                        HStack(spacing: 6) {
                            AppleIntelligenceMark()
                            Text("Enable Apple Intelligence integration")
                            ExperimentalMark()
                        }
                    }
                    Text("Describe the whole job in a sentence in the Size popover; it runs on this Mac and nothing leaves it. When off, the field there reads short phrases only.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Manage sheet and artwork sizes: favorites, hide built-ins, add and delete your own,
/// import and export the presets file.
private struct SizesPane: View {
    @State private var presets = Presets(user: PresetsFile())
    @State private var kind = PresetKind.sheet
    @State private var name = ""
    @State private var w = 210.0
    @State private var h = 297.0
    @State private var error: String?

    var body: some View {
        UnitsReader { units in
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        Text("Sheet sizes").tag(PresetKind.sheet)
                        Text("Artwork sizes").tag(PresetKind.artwork)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Section {
                    ForEach(rows(), id: \.name) { r in
                        HStack {
                            Button { toggle { try $0.setFavorite(kind, r.name, !r.favorite) } } label: {
                                Image(systemName: r.favorite ? "star.fill" : "star").foregroundStyle(r.favorite ? Color.favoriteStar : Color.secondary)
                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .help(r.favorite ? "Remove from favorites" : "Add to favorites")
                            .accessibilityLabel(r.favorite ? "Remove \(r.name) from favorites" : "Add \(r.name) to favorites")
                            Text(r.name).foregroundStyle(r.hidden ? .secondary : .primary)
                            if r.custom { Text("yours").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text(units.format(r.w, r.h)).foregroundStyle(.secondary)
                            Button { toggle { try $0.setHidden(kind, r.name, !r.hidden) } } label: {
                                Image(systemName: r.hidden ? "eye.slash" : "eye")
                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .help(r.hidden ? "Show in menus" : "Hide from menus")
                            .accessibilityLabel(r.hidden ? "Show \(r.name)" : "Hide \(r.name)")
                            if r.custom {
                                Button { toggle { try $0.delete(kind, r.name) } } label: {
                                    Image(systemName: "trash").frame(width: 24, height: 24).contentShape(Rectangle())
                                }
                                    .buttonStyle(.borderless)
                                    .help("Delete this size")
                                    .accessibilityLabel("Delete \(r.name)")
                            }
                        }
                    }
                } footer: {
                    Text("Starred sizes come first in menus. Hidden sizes still work when a project names them.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Section(kind == .sheet ? "Add a sheet size" : "Add an artwork size") {
                    TextField("Name", text: $name)
                    LengthField(title: "Width", mm: $w, range: 1...5000)
                    LengthField(title: "Height", mm: $h, range: 1...5000)
                    HStack {
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.primary)
                                .onAppear { AccessibilityNotification.Announcement(error).post() }
                        }
                        Spacer()
                        Button("Add") { add() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear { presets = PresetsStore.loadSeeded() }
        // Sync or Import while this is open.
        .onReceive(NotificationCenter.default.publisher(for: .settingsChanged)) { _ in presets = PresetsStore.loadSeeded() }
    }

    private struct Row { var name: String; var w: Double; var h: Double; var custom: Bool; var favorite: Bool; var hidden: Bool }

    private func rows() -> [Row] {
        // Every preset, hidden ones included, favorites first.
        if kind == .sheet {
            let visible = presets.listSheets()
            let hidden = (BuiltinPresets.sheets + presets.user.sheets).filter { presets.isHidden(.sheet, $0.name) }
            return visible.map { Row(name: $0.preset.name, w: $0.preset.w, h: $0.preset.h, custom: $0.custom, favorite: $0.favorite, hidden: false) }
                + hidden.map { Row(name: $0.name, w: $0.w, h: $0.h, custom: presets.user.sheets.map(\.name).contains($0.name), favorite: false, hidden: true) }
        }
        let visible = presets.listArtwork()
        let hidden = (BuiltinPresets.artwork + presets.user.artwork).filter { presets.isHidden(.artwork, $0.name) }
        return visible.map { Row(name: $0.preset.name, w: $0.preset.w, h: $0.preset.h, custom: $0.custom, favorite: $0.favorite, hidden: false) }
            + hidden.map { Row(name: $0.name, w: $0.w, h: $0.h, custom: presets.user.artwork.map(\.name).contains($0.name), favorite: false, hidden: true) }
    }

    private func toggle(_ change: (inout Presets) throws -> Void) {
        var copy = presets
        do {
            try change(&copy)
            try PresetsStore.save(copy)
            presets = copy
            error = nil
        } catch let e as ProjectError {
            error = e.message
        } catch {
            self.error = "That didn't work: \(error.localizedDescription)"
        }
    }

    private func add() {
        let n = name.trimmingCharacters(in: .whitespaces)
        toggle { p in
            if kind == .sheet { try p.add(sheet: .init(name: n, w: w, h: h)) } else { try p.add(artwork: .init(name: n, w: w, h: h)) }
        }
        if error == nil { name = "" }
    }
}

