// Help: the full docs are on the website (Help ▸ Repeat & Crop Help opens them); the app
// keeps a Keyboard Shortcuts window, since shortcuts must match the installed version.

import SwiftUI

enum Shortcuts {
    /// "k KEYS|Action" rows and "**Heading**" lines (see `HelpBlock`).
    static let rows: [String] = [
            "**Files**",
            "k ⇧⌘A|Add Artwork", "k ⌘E|Export", "k ⌘P|Print",
            "**Settings**",
            "k ⌘1|Sheet", "k ⌘2|Size and Copies", "k ⌘3|Bleed and Spacing", "k ⌘4|Crop Marks", "k ⇧⌘L|Landscape",
            "**View**",
            "k ⌘+ / ⌘−|Zoom In / Zoom Out (or pinch)", "k ⌘0|Zoom to Fit", "k ⌥⌘L|Artwork List", "k ⌥⌘M|Messages",
            "k ⌃⌘U|Switch Units (mm, in, px)", "k ⌥⌘→ / ⌥⌘←|Next / Previous Sheet",
            "**Artwork**",
            "k ⌥⌘] / ⌥⌘[|Next / Previous Artwork", "k ⌥⌘D|Deselect", "k ⌘⌫|Remove the Selected Artwork",
            "k ⌃⌘ arrows|Move the Selected Item", "k Arrow keys|Move the focused item on the sheet (⇧ for 10 mm)",
            "**Help**",
            "k ⌘?|Repeat & Crop Help (the docs, in your browser)", "k ⌘/|Keyboard Shortcuts",
    ]
}

struct ShortcutsView: View {
    static let windowID = "shortcuts"

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(HelpBlock.blocks(Shortcuts.rows).enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .paragraph(let p):
                            Text((try? AttributedString(markdown: p)) ?? AttributedString(p)).padding(.top, 6)
                                .accessibilityAddTraits(.isHeader)
                        case .keys(let rows):
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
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

/// Paragraphs grouped for drawing: consecutive "k " rows become one shortcut table.
enum HelpBlock {
    case paragraph(String)
    case keys([(keys: String, action: String)])

    static func blocks(_ paragraphs: [String]) -> [HelpBlock] {
        var out: [HelpBlock] = []
        for p in paragraphs {
            if p.hasPrefix("k "), let bar = p.firstIndex(of: "|") {
                let row = (keys: String(p[p.index(p.startIndex, offsetBy: 2)..<bar]), action: String(p[p.index(after: bar)...]))
                if case .keys(var rows)? = out.last { rows.append(row); out[out.count - 1] = .keys(rows) } else { out.append(.keys([row])) }
            } else {
                out.append(.paragraph(p))
            }
        }
        return out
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
