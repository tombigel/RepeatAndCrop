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
            CommandGroup(after: .toolbar) {
                Button("Switch Units") {
                    let d = UserDefaults.standard
                    let now = LengthUnit(rawValue: d.string(forKey: Units.storageKey) ?? "") ?? .regionDefault
                    let all = LengthUnit.allCases
                    d.set(all[(all.firstIndex(of: now)! + 1) % all.count].rawValue, forKey: Units.storageKey)
                }
                .keyboardShortcut("u", modifiers: [.command, .control])
            }
        }

        Settings {
            SettingsView()
        }
    }
}

