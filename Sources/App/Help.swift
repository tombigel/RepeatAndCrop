// Help ▸ Repeat & Crop Help: short topics in a window of their own. Markdown text drawn
// by SwiftUI; no web view, nothing fetched.

import SwiftUI

struct HelpTopic: Identifiable, Hashable {
    /// The same icon the app shows for it: a bottom bar icon, or a system symbol.
    enum Icon: Hashable { case bar(BarItem), symbol(String) }
    let id: String
    let title: String
    let icon: Icon
    let paragraphs: [String]

    init(id: String, title: String, symbol: String, paragraphs: [String]) {
        (self.id, self.title, self.icon, self.paragraphs) = (id, title, .symbol(symbol), paragraphs)
    }

    init(id: String, title: String, bar: BarItem, paragraphs: [String]) {
        (self.id, self.title, self.icon, self.paragraphs) = (id, title, .bar(bar), paragraphs)
    }
}

enum HelpTopics {
    // Paragraphs are Markdown (bold, italic, `code`). A paragraph starting with "- " is a
    // bullet; "$ " a command, shown as code; "k KEYS|Action" a row of a shortcut table
    // (consecutive rows form one table).
    static let all: [HelpTopic] = [
        .init(id: "start", title: "Getting started", symbol: "book", paragraphs: [
            "Repeat & Crop puts copies of your artwork on sheets of paper, ready to print and cut.",
            "**Add artwork:** drop JPEG, PNG, PDF or SVG files on the window, or choose **File ▸ Add Artwork** (⇧⌘A). One artwork fills the sheet; with several, you get one of each on as few sheets as possible.",
            "**Set it up:** the bar at the bottom holds the settings: the sheet, the size and number of copies, bleed and spacing, and crop marks. The **Layout** menu has the same settings, with ⌘1 to ⌘4 to open them.",
            "**Print or export:** when it looks right, choose **Print** (⌘P) or **Export** (⌘E).",
        ]),
        .init(id: "layouts", title: "Layouts", symbol: "rectangle.stack", paragraphs: [
            "A *layout* keeps a sheet, size and copies, bleed and spacing, and crop marks under a name, without the artwork. New projects start with the default layout.",
            "- **Layout ▸ Save Layout as Preset…** keeps this project's settings as a layout.",
            "- **Layout ▸ Apply Layout** puts one on this project and keeps its artwork. With page groups, it changes the sheet, spacing and crop marks, and each group keeps its own size.",
            "- **Settings ▸ Layouts** lists them: choose the one new projects start with, rename and delete them.",
            "**Settings ▸ Sync** has **Export…**, which saves your layouts, sizes and settings to a file, and **Import…**, which brings them in on another Mac. **Sync through iCloud Drive** keeps every Mac where it's on the same; settings it replaces are backed up.",
        ]),
        .init(id: "sheet", title: "Sheet size", bar: .sheet, paragraphs: [
            "Click the sheet icon (⌘1) to choose the paper and its orientation. Your favourite sizes come first; star a size to add it. Every size is under **All sizes**, grouped into paper, photo and large sheets.",
            "**Add custom size…** takes a width and height, and can keep it under a name. **Settings ▸ Sizes** lets you star, hide, add and remove sizes.",
        ]),
        .init(id: "size", title: "Size and copies", bar: .size, paragraphs: [
            "- **Fixed size** places every copy at the size you give, such as 85 × 55 mm for business cards.",
            "- **Number per sheet** makes them as large as fits that many on a sheet; it can be limited to a largest size.",
            "The link button next to width and height keeps their proportions while you change one of them.",
            "**Copies:**",
            "- **Auto** fills the sheet with one artwork, or places one of each when there are several.",
            "- **Fill the sheet** always fills it.",
            "- **Exact number** places that many of each.",
            "**Cover** fills the size and crops what doesn't fit; **Contain** shows the whole artwork with white around it. When the size has the artwork's own shape, the two look the same.",
            "On Macs with Apple Intelligence you can also describe the job in a sentence, such as *50 business cards with 3 mm bleed on A4*. It's experimental; check what it fills in.",
        ]),
        .init(id: "bleed", title: "Bleed and spacing", bar: .spacing, paragraphs: [
            "*Bleed* is extra artwork beyond the cut line, so a cut that is slightly off doesn't leave a white edge. 3 mm is common.",
            "- **Size includes bleed** on: the size you set is the artwork with its bleed, and the cut card is smaller. Off: the bleed is added around the size, and the card is cut at the size you set.",
            "- **Keep proportions** gives the longer side more bleed and the shorter side less, so the cut card has the artwork's shape. Each side gets between half and one and a half times the bleed.",
            "The popover tells you the final size after cutting.",
            "- **Gaps** are the space between items, across and down. With bleed, a gap of 0 lets the items touch so one cut separates two of them.",
            "- **Margin** keeps the edge of the paper clear; most printers can't print to the edge.",
            "- **Background colour** fills the space between items, so a cut that is slightly off doesn't show white. When all your artwork has one solid edge colour, the app sets it for you and tells you; you can turn that off in Settings.",
        ]),
        .init(id: "marks", title: "Crop marks", bar: .marks, paragraphs: [
            "- **Page edges** (for a guillotine): short lines in the margin, in line with every cut.",
            "- **Around each item:** short lines at the corners of every item, for cutting each one by hand.",
            "- **Crosses over the items:** small crosses where items meet.",
            "Marks are thin and black by default. **Automatic colour** makes each mark black or white, whichever shows on what's under it. A **white outline** helps on busy artwork.",
        ]),
        .init(id: "several", title: "Several artworks", symbol: "photo.on.rectangle.angled", paragraphs: [
            "Click an artwork on the sheet, or in the **Artwork list** (⌥⌘L), to change its own settings in the inspector: its own size and bleed, or its own number of copies.",
            "An artwork with its own number of copies gets exactly that many; the others share the rest of the sheet.",
            "Artwork is kept inside the project file by default. **Link to the File Instead** keeps only a reference to a file in the project's folder.",
        ]),
        .init(id: "place", title: "Placing by hand", symbol: "cursorarrow", paragraphs: [
            "Drag an item to move it, or select it and use the arrow keys (⇧ moves 10 mm). The layout is then *pinned*: every item stays where it is.",
            "Choose **Back to Automatic Layout** in the Layout menu, or in the banner above the sheet, to let the app place them again.",
        ]),
        .init(id: "output", title: "Print and export", symbol: "printer", paragraphs: [
            "**Print** sends the sheets to a printer at actual size. Check that the printer doesn't scale them (**Scale 100%**).",
            "**Export** saves a PDF for print, with your artwork placed exactly as given, nothing resampled. It can also save:",
            "- a **smaller PDF**, with photos scaled to a resolution you choose;",
            "- one **PNG**, **JPEG** or **TIFF** image per sheet.",
        ]),
        .init(id: "keys", title: "Keyboard shortcuts", symbol: "keyboard", paragraphs: [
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
            "Select an artwork to see its own settings in the sidebar; click empty space to close it.",
            "To Tab to every button and switch, turn on **System Settings ▸ Keyboard ▸ Keyboard navigation**. Everything in the bottom bar is also in the Layout menu.",
        ]),
        .init(id: "cli", title: "Command line", symbol: "terminal", paragraphs: [
            "The same engine runs from Terminal as `repeatcrop` (or `rnc`), installed with the app by Homebrew.",
            "$ repeatcrop card.png --size 85x55 --bleed 3 -o sheet.pdf",
            "$ repeatcrop card.png --layout \"Business cards\" -o sheet.pdf",
            "Run `repeatcrop --help` for every option.",
        ]),
    ]
}

struct HelpView: View {
    static let windowID = "help"
    /// Help ▸ … or a tip's "Learn more" opens this topic.
    @AppStorage("helpTopic") private var selection = "start"

    var body: some View {
        NavigationSplitView {
            List(HelpTopics.all, selection: Binding(get: { selection }, set: { selection = $0 ?? "start" })) { t in
                Label {
                    Text(t.title)
                } icon: {
                    switch t.icon {
                    case .bar(let item): BarIcon(item: item).frame(width: 18, height: 18)
                    case .symbol(let name): Image(systemName: name)
                    }
                }
                .tag(t.id)
                .listItemTint(.monochrome)   // plain icons, as in Settings
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            let topic = HelpTopics.all.first { $0.id == selection } ?? HelpTopics.all[0]
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(topic.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ForEach(Array(HelpBlock.blocks(topic.paragraphs).enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .paragraph(let p): HelpParagraph(text: p)
                        case .keys(let rows):
                            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                                    GridRow {
                                        Text(r.keys).foregroundStyle(.secondary).monospacedDigit().frame(width: 104, alignment: .leading)
                                        Text(r.action)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                            .padding(.leading, 4)
                        }
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    HelpFooter().padding(.horizontal, 28).padding(.vertical, 12)
                }
                .background(.bar)
            }
        }
    }
}

/// One paragraph: Markdown inline text, a bullet ("- "), or a command ("$ ").
private struct HelpParagraph: View {
    let text: String

    var body: some View {
        if text.hasPrefix("$ ") {
            Text(String(text.dropFirst(2)))
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        } else if text.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                inline(String(text.dropFirst(2)))
            }
            .padding(.leading, 4)
        } else {
            inline(text)
        }
    }

    private func inline(_ s: String) -> some View {
        let attributed = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        return Text(attributed).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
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
