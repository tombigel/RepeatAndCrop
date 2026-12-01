// Settings (mock artboard 5): General, New projects, Crop marks, Sizes.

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

    /// A new project with the user's defaults over the spec's (§10).
    static func newProject() -> Project {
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

struct SettingsView: View {
    static let tabKey = "settingsTab"
    enum Tab: String { case general, projects, marks, sizes }
    @AppStorage(tabKey) private var tab = Tab.general.rawValue

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general.rawValue)
            ProjectSettings().tabItem { Label("New projects", systemImage: "doc.badge.plus") }.tag(Tab.projects.rawValue)
            MarkSettings().tabItem { Label("Crop marks", systemImage: "crop") }.tag(Tab.marks.rawValue)
            SizesPane().tabItem { Label("Sizes", systemImage: "star") }.tag(Tab.sizes.rawValue)
        }
        .frame(width: 520)
    }
}

private struct GeneralSettings: View {
    @AppStorage(Units.storageKey) private var unit = LengthUnit.regionDefault.rawValue
    @AppStorage(Units.dpiKey) private var dpi = 300.0
    @AppStorage(SmartField.settingKey) private var smart = true

    var body: some View {
        Form {
            Section("Units") {
                Picker("Show lengths in", selection: $unit) {
                    ForEach(LengthUnit.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                NumberField(title: "Pixels counted at", value: $dpi, suffix: "dpi", range: 1...10000, step: 50, digits: 0)
                Text("Used when lengths show in px. Projects always store millimetres. View ▸ Switch Units (⌃⌘U) goes to the next unit.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if SmartField.isAvailable {
                Section {
                    Toggle(isOn: $smart) {
                        HStack(spacing: 6) {
                            Text("Describe jobs with Apple Intelligence")
                            ExperimentalBadge()
                        }
                    }
                    Text("Describe the whole job in a sentence in the Size popover; it runs on this Mac and nothing leaves it. When off, the field there reads short phrases only.")
                        .font(.callout).foregroundStyle(.secondary)
                } header: {
                    HStack(spacing: 6) { AppleIntelligenceMark(); Text("Apple Intelligence") }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 300)
    }
}

private struct ProjectSettings: View {
    @AppStorage(AppDefaults.sheetKey) private var sheet = ""
    @AppStorage(AppDefaults.bleedKey) private var bleed = 3.0
    @AppStorage(AppDefaults.bleedAroundKey) private var around = true
    @AppStorage(AppDefaults.autoBackgroundKey) private var autoBackground = true
    @AppStorage(AppDefaults.lowDPIKey) private var lowDPI = 200.0
    @State private var sheets: [SheetPreset] = []

    var body: some View {
        Form {
            Section("New projects") {
                Picker("Sheet size", selection: $sheet) {
                    Text("From my region").tag("")
                    ForEach(sheets, id: \.name) { Text($0.name).tag($0.name) }
                }
                LengthField(title: "Bleed", mm: $bleed, range: 0...100)
                Toggle("Size already includes the bleed", isOn: Binding(get: { !around }, set: { around = !$0 }))
            }
            Section("While working") {
                Toggle("Match background to artwork edges", isOn: $autoBackground)
                Text("When every artwork has one solid edge colour, the gaps are filled with it. You'll get a notification and can undo.")
                    .font(.callout).foregroundStyle(.secondary)
                NumberField(title: "Warn below", value: $lowDPI, suffix: "dpi", range: 50...1200, step: 10, digits: 0)
            }
        }
        .formStyle(.grouped)
        .frame(height: 380)
        .onAppear { sheets = ((try? PresetsStore.load()) ?? Presets(user: PresetsFile())).listSheets().map(\.preset) }
    }
}

private struct MarkSettings: View {
    @AppStorage(AppDefaults.marksPresetKey) private var preset = MarksPreset.guillotine.rawValue
    @AppStorage(AppDefaults.markWeightKey) private var weight = 0.25
    @AppStorage(AppDefaults.markColorKey) private var color = "#000000"
    @AppStorage(AppDefaults.markOutlineKey) private var outline = false

    var body: some View {
        Form {
            Section("New projects start with") {
                Picker("Style", selection: $preset) {
                    ForEach(MarksPreset.allCases.filter { $0 != .custom }) { Text($0.label).tag($0.rawValue) }
                }
                NumberField(title: "Weight", value: $weight, suffix: "pt", range: 0.05...10, step: 0.05)
                Toggle("Automatic colour (black or white)", isOn: Binding(get: { color == "auto" }, set: { color = $0 ? "auto" : "#000000" }))
                if color != "auto" {
                    ColorPicker("Colour", selection: Binding(get: { Color(hex: color) }, set: { color = $0.hex }), supportsOpacity: false)
                }
                Toggle("White outline", isOn: $outline)
            }
        }
        .formStyle(.grouped)
        .frame(height: 260)
    }
}

/// Manage sheet and artwork sizes: favourites, hide built-ins, add and delete your own,
/// import and export the presets file.
private struct SizesPane: View {
    @State private var presets = Presets(user: PresetsFile())
    @State private var kind = PresetKind.sheet
    @State private var name = ""
    @State private var w = 210.0
    @State private var h = 297.0
    @State private var error: String?
    @State private var importing = false
    @State private var exporting = false

    var body: some View {
        UnitsReader { units in
            VStack(alignment: .leading, spacing: 10) {
                Picker("Kind", selection: $kind) {
                    Text("Sheet sizes").tag(PresetKind.sheet)
                    Text("Artwork sizes").tag(PresetKind.artwork)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                List {
                    ForEach(rows(), id: \.name) { r in
                        HStack {
                            Button { toggle { try $0.setFavourite(kind, r.name, !r.favourite) } } label: {
                                Image(systemName: r.favourite ? "star.fill" : "star").foregroundStyle(r.favourite ? Color.favouriteStar : Color.secondary)
                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .help(r.favourite ? "Remove from favourites" : "Add to favourites")
                            .accessibilityLabel(r.favourite ? "Remove \(r.name) from favourites" : "Add \(r.name) to favourites")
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
                }
                .frame(height: 230)
                HStack {
                    TextField("Name", text: $name).frame(width: 150)
                    LengthField(title: "Width", mm: $w, range: 1...5000)
                    LengthField(title: "Height", mm: $h, range: 1...5000)
                    Button("Add") { add() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.primary)
                        .onAppear { AccessibilityNotification.Announcement(error).post() }
                }
                HStack {
                    Button("Import…") { importing = true }
                    Button("Export…") { exporting = true }
                    Spacer()
                    Text("Hidden sizes still work when a project names them.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .onAppear { presets = PresetsStore.loadSeeded() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            toggle { p in
                guard let data = Inspector.read(url: url) else { throw ProjectError(message: "That file can't be read.") }
                try p.importFile(try PresetsFile.decode(data), replace: false)
            }
        }
        .fileExporter(isPresented: $exporting, document: PresetsDocument(data: presets.user.encoded()), contentType: .json,
                      defaultFilename: "Repeat & Crop sizes.json") { _ in }
    }

    private struct Row { var name: String; var w: Double; var h: Double; var custom: Bool; var favourite: Bool; var hidden: Bool }

    private func rows() -> [Row] {
        // Every preset, hidden ones included, favourites first.
        if kind == .sheet {
            let visible = presets.listSheets()
            let hidden = (BuiltinPresets.sheets + presets.user.sheets).filter { presets.isHidden(.sheet, $0.name) }
            return visible.map { Row(name: $0.preset.name, w: $0.preset.w, h: $0.preset.h, custom: $0.custom, favourite: $0.favourite, hidden: false) }
                + hidden.map { Row(name: $0.name, w: $0.w, h: $0.h, custom: presets.user.sheets.map(\.name).contains($0.name), favourite: false, hidden: true) }
        }
        let visible = presets.listArtwork()
        let hidden = (BuiltinPresets.artwork + presets.user.artwork).filter { presets.isHidden(.artwork, $0.name) }
        return visible.map { Row(name: $0.preset.name, w: $0.preset.w, h: $0.preset.h, custom: $0.custom, favourite: $0.favourite, hidden: false) }
            + hidden.map { Row(name: $0.name, w: $0.w, h: $0.h, custom: presets.user.artwork.map(\.name).contains($0.name), favourite: false, hidden: true) }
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

/// The presets file for Export.
struct PresetsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
