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
            ZoomCommands()
        }

        Settings {
            SettingsView()
        }
    }
}


// MARK: - View ▸ Zoom

struct WorkspaceKey: FocusedValueKey { typealias Value = Workspace }
extension FocusedValues {
    var workspace: Workspace? {
        get { self[WorkspaceKey.self] }
        set { self[WorkspaceKey.self] = newValue }
    }
}

/// View ▸ Zoom In (⌘+), Zoom Out (⌘−), Zoom to Fit (⌘0) for the front window's sheet.
struct ZoomCommands: Commands {
    @FocusedValue(\.workspace) private var workspace

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            Button("Zoom In") { set(workspace.map { $0.zoom * 1.25 }) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(workspace == nil || (workspace?.zoom ?? 1) >= Workspace.zoomRange.upperBound)
            Button("Zoom Out") { set(workspace.map { $0.zoom / 1.25 }) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(workspace == nil || (workspace?.zoom ?? 1) <= Workspace.zoomRange.lowerBound)
            Button("Zoom to Fit") { set(1) }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(workspace == nil || (workspace?.zoom ?? 1) == 1)
            Divider()
        }
    }

    private func set(_ z: Double?) {
        guard let workspace, let z else { return }
        let clamped = min(Workspace.zoomRange.upperBound, max(Workspace.zoomRange.lowerBound, z))
        workspace.zoom = abs(clamped - 1) < 0.01 ? 1 : clamped
    }
}
