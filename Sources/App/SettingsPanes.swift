// Settings ▸ General's "Settings" section (Export, Import, iCloud sync) and the Layouts pane.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Export, Import, sync

struct SettingsFileSection: View {
    @State private var syncOn = Sync.isEnabled
    @State private var status = Sync.statusText
    @State private var message: String?

    var body: some View {
        Section("Settings") {
            Toggle(isOn: Binding(get: { syncOn }, set: { setSync($0) })) {
                Text("Sync through iCloud Drive")
                Text("Layouts, sizes and these settings, the same on every Mac where sync is on.")
            }
            .disabled(!Sync.isAvailable && !syncOn)
            if syncOn {
                HStack {
                    Text(verbatim: status)
                        .foregroundStyle(Sync.lastError == nil ? Color.secondary : Color.orange)
                        .font(.callout)
                    Spacer()
                    Button("Show File") { NSWorkspace.shared.activateFileViewerSelecting([Sync.file]) }
                        .help("Show the settings file in iCloud Drive")
                    Button("Backups") {
                        try? FileManager.default.createDirectory(at: Sync.backupsFolder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(Sync.backupsFolder)
                    }
                    .help("Settings replaced by sync or Import. Bring one back with Import…")
                }
            } else if !Sync.isAvailable {
                Text("Turn on iCloud Drive in System Settings to sync.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("Export…") { exportSettings() }
                    .help("Save your layouts, sizes and settings to a file")
                Button("Import…") { importSettings() }
                    .help("Load settings from a file exported on this or another Mac")
                Spacer()
            }
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary)
                    .onAppear { AccessibilityNotification.Announcement(message).post() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .syncChanged)) { _ in
            syncOn = Sync.isEnabled
            status = Sync.statusText
        }
    }

    private func setSync(_ on: Bool) {
        if !on {
            Sync.disable()
            message = "Sync is off. The settings file stays in iCloud Drive."
            return
        }
        guard Sync.isAvailable else { message = "Turn on iCloud Drive in System Settings first."; return }
        let warn = NSAlert()
        warn.messageText = "Sync settings through iCloud Drive?"
        warn.informativeText = "Your layouts, sizes and settings will be the same on every Mac where sync is on.\n\nA change on any of them applies to all of them, including deleting a layout. \(SettingsFile.appName) backs up the settings it replaces, so you can bring them back with Import."
        warn.addButton(withTitle: "Turn On Sync")
        warn.addButton(withTitle: "Cancel")
        guard warn.runModal() == .alertFirstButtonReturn else { syncOn = false; return }
        var keep = Sync.Source.thisMac
        switch Sync.remoteState() {
        case .none, .same:
            keep = .iCloud
        case .unreadable(let why):
            let alert = NSAlert()
            alert.messageText = "The settings in iCloud Drive can’t be used"
            alert.informativeText = why + "\n\nThis Mac’s settings will replace them (the old file is backed up)."
            alert.addButton(withTitle: "Use This Mac’s Settings")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { syncOn = false; return }
        case .different(let file, let changes):
            let alert = NSAlert()
            alert.messageText = "iCloud Drive already has \(SettingsFile.appName) settings"
            let from = Presets(user: file).macPreferences[MacPreferences.computerKey]?.string.map { " from \($0)" } ?? ""
            alert.informativeText = "They\(from) differ from this Mac’s in \(SettingsFile.list(changes)). Which should every Mac use? The other is backed up."
            alert.addButton(withTitle: "Use iCloud Settings")
            alert.addButton(withTitle: "Use This Mac’s")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: keep = .iCloud
            case .alertSecondButtonReturn: keep = .thisMac
            default: syncOn = false; return
            }
        }
        if let error = Sync.enable(keep: keep) {
            message = error
            syncOn = false
        } else {
            syncOn = true
            message = keep == .iCloud ? "Sync is on. Using the settings from iCloud Drive." : "Sync is on."
        }
        status = Sync.statusText
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(SettingsFile.appName) Settings.json"
        panel.message = "Save your layouts, sizes and settings to a file you can import on another Mac."
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SettingsFile.exportData().write(to: url, options: .atomic)
            message = "Exported to " + url.lastPathComponent
        } catch {
            message = "Couldn’t export: " + error.localizedDescription
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        if FileManager.default.fileExists(atPath: Sync.backupsFolder.path) { panel.directoryURL = nil }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.lastPathComponent.unicodeScalars.filter { $0.properties.generalCategory != .control }.map(String.init).joined()
        let file: PresetsFile
        do { file = try SettingsFile.read(url) } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn’t import “\(name)”"
            alert.informativeText = (error as? ProjectError)?.message ?? error.localizedDescription
            alert.runModal()
            return
        }
        let changes = SettingsFile.changes(file)
        guard !changes.isEmpty else { message = "“\(name)” has the same settings as this Mac."; return }
        let alert = NSAlert()
        alert.messageText = "Import settings from “\(name)”?"
        alert.informativeText = "It changes \(SettingsFile.list(changes)).\n\nReplace uses the file as it is. Add keeps your layouts and sizes and adds the file’s. Your current settings are backed up either way."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        let answer = alert.runModal()
        guard answer != .alertThirdButtonReturn else { return }
        Sync.backup(SettingsFile.exportData(), "before importing \(name)")
        do {
            if answer == .alertFirstButtonReturn {
                try SettingsFile.apply(file)
            } else {
                var p = PresetsStore.loadSeeded()
                try p.importFile(file, replace: false)
                try PresetsStore.save(p)
                MacPreferences.apply(Presets(user: file).macPreferences)
            }
            message = "Imported settings."
        } catch {
            message = "Couldn’t import: " + ((error as? ProjectError)?.message ?? error.localizedDescription)
        }
    }
}

// MARK: - Layouts

/// Layout presets (§11): the list, which one new projects start from, and an editor
/// with the same popovers as the window's bar.
struct LayoutsPane: View {
    @State private var presets = Presets(user: PresetsFile())
    @State private var selection: String?
    @State private var open: BarItem?
    @State private var error: String?
    @State private var renaming = ""

    var body: some View {
        UnitsReader { units in
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 0) {
                    List(selection: $selection) {
                        ForEach(presets.listLayouts(), id: \.preset.name) { row in
                            HStack {
                                Text(row.preset.name)
                                Spacer()
                                if row.isDefault {
                                    Text("Default").font(.caption).foregroundStyle(.secondary)
                                } else if !row.custom {
                                    Text("built in").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .tag(row.preset.name)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(width: 190, height: 300)
                    HStack(spacing: 0) {
                        Button { duplicate() } label: { Image(systemName: "plus").frame(width: 24, height: 22) }
                            .help("New layout from the selected one")
                            .accessibilityLabel("New layout from the selected one")
                        Button { delete() } label: { Image(systemName: "minus").frame(width: 24, height: 22) }
                            .disabled(selected?.custom != true)
                            .help("Delete the selected layout")
                            .accessibilityLabel("Delete the selected layout")
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
                }
                if let row = selected {
                    detail(row, units: units)
                } else {
                    Text("Choose a layout").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(20)
        }
        .frame(height: 380)
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .settingsChanged)) { _ in reload() }
        .onChange(of: selection) { renaming = selection ?? ""; open = nil }
    }

    private var selected: (preset: LayoutPreset, custom: Bool, isDefault: Bool)? {
        presets.listLayouts().first { Presets.same($0.preset.name, selection ?? "") }
    }

    @ViewBuilder
    private func detail(_ row: (preset: LayoutPreset, custom: Bool, isDefault: Bool), units: Units) -> some View {
        let project = row.preset.layout.project
        VStack(alignment: .leading, spacing: 12) {
            if row.custom {
                TextField("Name", text: $renaming)
                    .onSubmit { rename(row.preset.name) }
                    .accessibilityLabel("Layout name")
            } else {
                Text(row.preset.name).font(.headline)
            }
            Text(LayoutsPane.summary(project, units: units)).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if row.custom {
                HStack(spacing: 6) {
                    editButton(.sheet, label: "Sheet", binding: binding(row.preset.name))
                    editButton(.size, label: "Size and count", binding: binding(row.preset.name))
                    editButton(.spacing, label: "Bleed and spacing", binding: binding(row.preset.name))
                    editButton(.marks, label: "Crop marks", binding: binding(row.preset.name))
                }
                .padding(4)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            } else {
                Text("Built-in layouts can't be changed. Add one from it with + to make your own.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Use for New Projects") { change { try $0.setDefaultLayout(row.preset.name) } }
                    .disabled(row.isDefault)
                if row.isDefault {
                    Text("New projects start with this layout.").font(.callout).foregroundStyle(.secondary)
                }
            }
            Text("In a project, Layout ▸ Apply Layout uses one, and Layout ▸ Save Layout as Preset… adds one.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout)
                    .onAppear { AccessibilityNotification.Announcement(error).post() }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func editButton(_ item: BarItem, label: String, binding: Binding<Project>) -> some View {
        let isOpen = Binding(get: { open == item }, set: { open = $0 ? item : nil })
        return Button { open = open == item ? nil : item } label: {
            BarIcon(item: item).frame(width: 18, height: 18).frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(open == item ? Color.accentColor : Color.primary)
        .background(open == item ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .help(label)
        .accessibilityLabel(label)
        .popover(isPresented: isOpen, arrowEdge: .bottom) {
            Group {
                switch item {
                case .sheet: LayoutSheetForm(project: binding).frame(width: 290)
                case .size: SizePopover(project: binding).frame(width: item.popoverWidth)
                case .spacing: SpacingPopover(project: binding).frame(width: item.popoverWidth)
                case .marks: MarksPopover(project: binding).frame(width: item.popoverWidth)
                }
            }
            .popoverSurface()
        }
    }

    /// The layout as a project, saved on every change.
    private func binding(_ name: String) -> Binding<Project> {
        Binding(get: { presets.layout(named: name)?.layout.project ?? LayoutCommand.defaultProject(art: []) },
                set: { p in change { try $0.saveLayout(.init(name: presets.layout(named: name)?.name ?? name, layout: LayoutSettings(p))) } })
    }

    /// "A4 portrait · 85 × 55 mm, fills the sheet · bleed 3 mm · Page edges".
    static func summary(_ p: Project, units: Units) -> String {
        let sheet = (p.sheet.size.preset ?? units.format(p.sheet.size.w, p.sheet.size.h)) + " " + p.sheet.orientation.rawValue
        return [sheet, SizePhrase.describe(p, units: units), "bleed " + units.format(p.grid.bleed), "marks: " + MarksPreset.of(p.marks).label]
            .joined(separator: " · ")
    }

    private func reload() {
        presets = PresetsStore.loadSeeded()
        if selected == nil { selection = presets.defaultLayout.name }
    }

    private func change(_ edit: (inout Presets) throws -> Void) {
        var copy = presets
        do {
            try edit(&copy)
            try PresetsStore.save(copy)
            presets = copy
            error = nil
        } catch let e as ProjectError {
            error = e.message
        } catch {
            self.error = "That didn't work: \(error.localizedDescription)"
        }
    }

    private func duplicate() {
        let source = selected?.preset ?? presets.defaultLayout
        var n = 2
        var name = source.name + " copy"
        while presets.layout(named: name) != nil { name = source.name + " copy \(n)"; n += 1 }
        change { try $0.saveLayout(.init(name: name, layout: source.layout)) }
        if error == nil { selection = name }
    }

    private func delete() {
        guard let row = selected, row.custom else { return }
        let alert = NSAlert()
        alert.messageText = "Delete the layout “\(row.preset.name)”?"
        alert.informativeText = row.isDefault ? "New projects will start with Standard." : "Projects made with it keep their settings."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        change { try $0.deleteLayout(row.preset.name) }
        selection = presets.defaultLayout.name
    }

    private func rename(_ old: String) {
        let new = renaming.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != old else { renaming = old; return }
        change { try $0.renameLayout(old, to: new) }
        if error == nil { selection = new } else { renaming = old }
    }
}

/// The sheet part of a layout: size and orientation (margin is under Bleed and spacing).
private struct LayoutSheetForm: View {
    @Binding var project: Project
    @State private var sheets: [SheetPreset] = []

    var body: some View {
        Form {
            Picker("Size", selection: Binding(get: { project.sheet.size.preset ?? "" }, set: { name in
                if let s = sheets.first(where: { $0.name == name }) { project.sheet.size = .init(w: s.w, h: s.h, preset: s.name) }
            })) {
                if project.sheet.size.preset == nil || !sheets.contains(where: { $0.name == project.sheet.size.preset }) {
                    Text(project.sheet.size.preset ?? "Custom").tag(project.sheet.size.preset ?? "")
                }
                ForEach(sheets, id: \.name) { Text($0.name).tag($0.name) }
            }
            Picker("Orientation", selection: $project.sheet.orientation) {
                Text("Portrait").tag(Project.Orientation.portrait)
                Text("Landscape").tag(Project.Orientation.landscape)
            }
            .pickerStyle(.segmented)
        }
        .popoverForm()
        .onAppear { sheets = PresetsStore.loadSeeded().listSheets().map(\.preset) }
    }
}

// MARK: - Bar icons as images (Settings tabs)

extension BarIcon {
    /// The icon as a template image, for places that take only an image.
    @MainActor static func image(_ item: BarItem, size: CGFloat = 18) -> NSImage {
        let renderer = ImageRenderer(content: BarIcon(item: item).frame(width: size, height: size).foregroundStyle(.black))
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage(size: NSSize(width: size, height: size))
        image.isTemplate = true
        return image
    }
}
