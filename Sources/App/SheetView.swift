// The sheet in the middle of the window: the rendered PDF page (so the preview is
// exactly what prints), with one accessible, selectable element per item on top.

import SwiftUI

struct SheetView: View {
    let project: Project
    let layout: Layout
    @Bindable var workspace: Workspace
    /// Room kept free at the bottom for the floating bar.
    var bottomInset: CGFloat = 80

    var body: some View {
        let geometry = SheetGeometry(project)
        let count = max(1, layout.sheets.count)
        let index = min(workspace.sheetIndex, count - 1)

        GeometryReader { proxy in
            let room = CGSize(width: proxy.size.width - 64, height: proxy.size.height - bottomInset - 72)
            let scale = max(0.1, min(room.width / geometry.width, room.height / geometry.height))
            let size = CGSize(width: geometry.width * scale, height: geometry.height * scale)

            VStack(spacing: 12) {
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(.white)
                    Canvas { context, canvasSize in
                        guard let page = workspace.preview?.page(at: index + 1) else { return }
                        let box = page.getBoxRect(.mediaBox)
                        context.withCGContext { cg in
                            cg.translateBy(x: 0, y: canvasSize.height)
                            cg.scaleBy(x: canvasSize.width / box.width, y: -canvasSize.height / box.height)
                            cg.drawPDFPage(page)
                        }
                    }
                    .accessibilityHidden(true)
                    if index < layout.sheets.count {
                        items(layout.sheets[index].items, sheet: index, scale: scale)
                    }
                }
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Sheet \(index + 1) of \(count)")

                pager(index: index, count: count)
            }
            .frame(width: proxy.size.width, height: proxy.size.height - bottomInset, alignment: .center)
        }
    }

    private func items(_ items: [Layout.Item], sheet: Int, scale: CGFloat) -> some View {
        let names = Dictionary(project.artwork.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return ForEach(Array(items.enumerated()), id: \.offset) { i, item in
            let selected = workspace.selection == item.artwork
            Button {
                workspace.selection = selected ? nil : item.artwork
            } label: {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .overlay(
                        Rectangle().strokeBorder(Color.accentColor, lineWidth: selected ? 2.5 : 0)
                    )
            }
            .buttonStyle(.plain)
            .frame(width: item.w * scale, height: item.h * scale)
            .offset(x: item.x * scale, y: item.y * scale)
            .accessibilityLabel("\(names[item.artwork] ?? "Artwork"), item \(i + 1) on sheet \(sheet + 1)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(names[item.artwork] ?? "")
        }
    }

    private func pager(index: Int, count: Int) -> some View {
        let copies = layout.sheets.reduce(0) { $0 + $1.items.count }
        return HStack(spacing: 10) {
            Button { workspace.sheetIndex = index - 1 } label: { Image(systemName: "chevron.left") }
                .disabled(index == 0)
                .accessibilityLabel("Previous sheet")
            Text("Sheet \(index + 1) of \(count) · \(copies) \(copies == 1 ? "copy" : "copies")")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button { workspace.sheetIndex = index + 1 } label: { Image(systemName: "chevron.right") }
                .disabled(index >= count - 1)
                .accessibilityLabel("Next sheet")
        }
        .buttonStyle(.borderless)
    }
}
