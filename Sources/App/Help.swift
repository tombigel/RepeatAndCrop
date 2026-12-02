// Help: the full docs are on the website (Help ▸ Repeat & Crop Help opens them); the app
// keeps a Keyboard Shortcuts window, since shortcuts must match the installed version.

import SwiftUI

enum Shortcuts {
    typealias Row = (keys: String, action: String)
    static let groups: [(title: String, rows: [Row])] = [
        ("Files", [("⌘N", "New Project"), ("⌘T", "New Tab"), ("⌘O", "Open"), ("⌥⌘O", "Open in New Tab"), ("⌘S", "Save"),
                   ("⇧⌘A", "Add Artwork"), ("⌘E", "Export"), ("⌘P", "Print")]),
        ("Settings", [("⌘1", "Sheet"), ("⌘2", "Size and Copies"), ("⌘3", "Bleed and Spacing"), ("⌘4", "Crop Marks"), ("⇧⌘L", "Landscape")]),
        ("View", [("⌘+ / ⌘−", "Zoom In / Zoom Out (or pinch)"), ("⌘0", "Zoom to Fit"), ("⌥⌘L", "Artwork List"), ("⌥⌘M", "Messages"),
                  ("⌃⌘U", "Switch Units (mm, in, px)"), ("⌥⌘→ / ⌥⌘←", "Next / Previous Sheet")]),
        ("Artwork", [("⌥⌘] / ⌥⌘[", "Next / Previous Artwork"), ("⌥⌘D", "Deselect"), ("⌘⌫", "Remove the Selected Artwork"),
                     ("⌃⌘ arrows", "Move the Selected Item"), ("Arrow keys", "Move the focused item on the sheet (⇧ for 10 mm)")]),
        ("Help", [("⌘?", "Repeat & Crop Help (the docs, in your browser)"), ("⌘/", "Keyboard Shortcuts")]),
    ]
}

struct ShortcutsView: View {
    static let windowID = "shortcuts"

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Shortcuts.groups, id: \.title) { group in
                        Text(group.title).font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                            ForEach(group.rows, id: \.keys) { r in
                                GridRow {
                                    Text(r.keys).foregroundStyle(.secondary).monospacedDigit()
                                        .frame(width: 104, alignment: .leading)
                                    Text(r.action)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.leading, 4)
                    }
                    Text("Everything in the bottom bar is also in the Layout menu. To Tab to every button, turn on System Settings ▸ Keyboard ▸ Keyboard navigation.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                .textSelection(.enabled)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HelpFooter().padding(.horizontal, 24).padding(.vertical, 12).background(.bar)
        }
    }
}

/// Who made it and where to go next, as in Choose With's Help.
private struct HelpFooter: View {
    var body: some View {
        HStack(spacing: 4) {
            Text("Made by \(Credits.author) · Version \(Credits.version)")
                .foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 4) {
                Link("Docs", destination: Credits.docs())
                Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                Link(Credits.websiteName, destination: Credits.website)
                Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                Link("GitHub", destination: Credits.repo)
                Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                Link("Report a bug", destination: Credits.bugReport)
            }
        }
        .font(.callout)
    }
}
