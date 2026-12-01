// The app: one window per project document, plus Settings. Started from main.swift
// when the binary isn't run as the command line.

import SwiftUI

struct RepeatAndCropApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: ProjectDocument()) { file in
            ProjectWindow(document: file.$document, fileURL: file.fileURL)
        }
        .defaultSize(width: 1200, height: 820)
        .commands {
            // Print lives in the toolbar (⌘P) and prints the sheets, not the window.
            CommandGroup(replacing: .printItem) {}
        }

        Settings {
            SettingsView()
        }
    }
}

struct SettingsView: View {
    @AppStorage(Units.storageKey) private var unit = LengthUnit.regionDefault.rawValue
    @AppStorage(Units.dpiKey) private var dpi = 300.0
    @AppStorage(SmartField.settingKey) private var smart = true

    var body: some View {
        Form {
            Picker("Show lengths in", selection: $unit) {
                ForEach(LengthUnit.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            NumberField(title: "Pixels counted at", value: $dpi, suffix: "dpi", range: 1...10000)
            Text("Used when lengths show in px. Projects always store millimetres.")
                .font(.callout).foregroundStyle(.secondary)
            if SmartField.isAvailable {
                Toggle("Smart field (experimental)", isOn: $smart)
                Text("Describe the whole job in a sentence in the Size and count popover. Apple Intelligence reads it on this Mac. When off, the field reads short phrases only.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .padding(.vertical, 8)
    }
}
