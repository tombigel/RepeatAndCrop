// Settings ▸ General's "Settings" section (Export, Import, iCloud sync) and the Layouts pane.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Export, Import, sync

struct SettingsFileSection: View {
    @State private var syncOn = Sync.isEnabled
    @State private var status = Sync.statusText
    @State private var message: String?

    var body: some View {
        Section("iCloud Drive") {
            Toggle(isOn: Binding(get: { syncOn }, set: { setSync($0) })) {
                Text("Sync through iCloud Drive")
                Text("Layouts, sizes and settings stay the same on every Mac where sync is on.")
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
        }
        Section("Export and import") {
            Text("A file with your layouts, sizes and settings, to keep or to bring to another Mac. Import backs up your current settings first.")
                .font(.callout).foregroundStyle(.secondary)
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

/// Layout presets (§11): which one new projects start with, and the list to rename and
/// delete. Layouts are made from a project (Layout ▸ Save Layout as Preset…), not here.
struct LayoutsPane: View {
    @State private var presets = Presets(user: PresetsFile())
    @State private var error: String?
    @State private var renaming: String?
    @State private var newName = ""

    var body: some View {
        UnitsReader { units in
            Form {
                Section {
                    Picker("New projects start with", selection: Binding(get: { presets.defaultLayout.name }, set: { name in
                        change { try $0.setDefaultLayout(name) }
                    })) {
                        ForEach(presets.listLayouts(), id: \.preset.name) { Text($0.preset.name).tag($0.preset.name) }
                    }
                }
                Section {
                    ForEach(presets.listLayouts(), id: \.preset.name) { row in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(row.preset.name)
                                    if row.isDefault {
                                        Text("Default").font(.caption).foregroundStyle(.secondary)
                                            .padding(.horizontal, 6).padding(.vertical, 1)
                                            .background(Color.secondary.opacity(0.15), in: Capsule())
                                    }
                                }
                                Text(LayoutsPane.summary(row.preset.layout.project, units: units))
                                    .font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if row.custom {
                                Button { newName = row.preset.name; renaming = row.preset.name } label: {
                                    Image(systemName: "pencil").frame(width: 24, height: 24).contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .help("Rename")
                                .accessibilityLabel("Rename \(row.preset.name)")
                                Button { delete(row.preset.name, isDefault: row.isDefault) } label: {
                                    Image(systemName: "trash").frame(width: 24, height: 24).contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .help("Delete")
                                .accessibilityLabel("Delete \(row.preset.name)")
                            } else {
                                Text("Built in").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Layouts")
                } footer: {
                    Text("To add one, set up a project the way you like it, then use Save Layout as Preset… in the Layout menu. Apply Layout, in the same menu, puts a layout on a project.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").font(.callout)
                        .onAppear { AccessibilityNotification.Announcement(error).post() }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear { presets = PresetsStore.loadSeeded() }
        .onReceive(NotificationCenter.default.publisher(for: .settingsChanged)) { _ in presets = PresetsStore.loadSeeded() }
        .alert("Rename Layout", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { rename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    /// "A4 portrait · 85 × 55 mm, fills the sheet · bleed 3 mm · marks: Page edges".
    static func summary(_ p: Project, units: Units) -> String {
        let sheet = (p.sheet.size.preset ?? units.format(p.sheet.size.w, p.sheet.size.h)) + " " + p.sheet.orientation.rawValue
        return [sheet, SizePhrase.describe(p, units: units), "bleed " + units.format(p.grid.bleed), "marks: " + MarksPreset.of(p.marks).label]
            .joined(separator: " · ")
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

    private func delete(_ name: String, isDefault: Bool) {
        let alert = NSAlert()
        alert.messageText = "Delete the layout “\(name)”?"
        alert.informativeText = isDefault ? "New projects will start with Standard." : "Projects made with it keep their settings."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        change { try $0.deleteLayout(name) }
    }

    private func rename() {
        guard let old = renaming else { return }
        renaming = nil
        let new = newName.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != old else { return }
        change { try $0.renameLayout(old, to: new) }
    }
}
