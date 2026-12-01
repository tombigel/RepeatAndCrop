// The sheet in the middle of the window: the rendered PDF page (so the preview is
// exactly what prints), with one accessible, selectable, movable element per item.
// Moving an item pins the layout: every item keeps its place (the spec's `manual`)
// until "Back to automatic".

import SwiftUI

struct SheetView: View {
    @Binding var project: Project
    let layout: Layout
    @Bindable var workspace: Workspace
    /// Room kept free at the bottom for the floating bar.
    var bottomInset: CGFloat = 80
    @State private var drag: (index: Int, offset: CGSize)?

    var body: some View {
        let geometry = SheetGeometry(project)
        let count = max(1, layout.sheets.count)
        let index = min(workspace.sheetIndex, count - 1)

        GeometryReader { proxy in
            let room = CGSize(width: proxy.size.width - 64, height: proxy.size.height - bottomInset - 96)
            let scale = max(0.1, min(room.width / geometry.width, room.height / geometry.height))
            let size = CGSize(width: geometry.width * scale, height: geometry.height * scale)

            VStack(spacing: 12) {
                if project.manual != nil { pinnedBanner }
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
                        items(layout.sheets[index].items, sheet: index, scale: scale, geometry: geometry)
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

    private var pinnedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "pin.fill").foregroundStyle(.orange).accessibilityHidden(true)
            Text("Items are pinned where you put them.")
            Button("Back to automatic") { project.manual = nil }
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
    }

    private func items(_ items: [Layout.Item], sheet: Int, scale: CGFloat, geometry: SheetGeometry) -> some View {
        let names = Dictionary(project.artwork.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return ForEach(Array(items.enumerated()), id: \.offset) { i, item in
            let selected = workspace.selection == item.artwork
            let moving = drag?.index == i ? drag!.offset : .zero
            Button {
                workspace.selection = selected ? nil : item.artwork
            } label: {
                Rectangle()
                    .fill(Color.accentColor.opacity(drag?.index == i ? 0.12 : 0))
                    .contentShape(Rectangle())
                    .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: selected || drag?.index == i ? 2.5 : 0))
            }
            .buttonStyle(.plain)
            .frame(width: item.w * scale, height: item.h * scale)
            .offset(x: item.x * scale + moving.width, y: item.y * scale + moving.height)
            .highPriorityGesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { v in drag = (i, v.translation) }
                    .onEnded { v in
                        drag = nil
                        move(sheet: sheet, index: i, item: item, by: CGSize(width: v.translation.width / scale, height: v.translation.height / scale), geometry: geometry)
                        workspace.selection = item.artwork
                    }
            )
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]) { press in
                let d: Double = press.modifiers.contains(.shift) ? 10 : 1
                let delta: CGSize
                switch press.key {
                case .leftArrow: delta = CGSize(width: -d, height: 0)
                case .rightArrow: delta = CGSize(width: d, height: 0)
                case .upArrow: delta = CGSize(width: 0, height: -d)
                default: delta = CGSize(width: 0, height: d)
                }
                move(sheet: sheet, index: i, item: item, by: delta, geometry: geometry)
                return .handled
            }
            .accessibilityLabel("\(names[item.artwork] ?? "Artwork"), item \(i + 1) on sheet \(sheet + 1)")
            .accessibilityValue(project.manual == nil ? "" : "pinned")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction(named: "Move left") { move(sheet: sheet, index: i, item: item, by: CGSize(width: -1, height: 0), geometry: geometry) }
            .accessibilityAction(named: "Move right") { move(sheet: sheet, index: i, item: item, by: CGSize(width: 1, height: 0), geometry: geometry) }
            .accessibilityAction(named: "Move up") { move(sheet: sheet, index: i, item: item, by: CGSize(width: 0, height: -1), geometry: geometry) }
            .accessibilityAction(named: "Move down") { move(sheet: sheet, index: i, item: item, by: CGSize(width: 0, height: 1), geometry: geometry) }
            .help("\(names[item.artwork] ?? ""): drag or use the arrow keys to move it")
        }
    }

    /// Pins the layout if needed, then moves one item by `delta` mm, snapped to 0.5 mm and
    /// kept on the sheet.
    private func move(sheet: Int, index: Int, item: Layout.Item, by delta: CGSize, geometry: SheetGeometry) {
        guard abs(delta.width) > 0.01 || abs(delta.height) > 0.01 else { return }
        if project.manual == nil {
            project.manual = Project.Manual(
                sheets: layout.sheets.count,
                items: layout.sheets.enumerated().flatMap { s, page in
                    page.items.map { Project.ManualItem(artwork: $0.artwork, sheet: s, x: $0.x, y: $0.y, rotation: $0.rotation) }
                })
        }
        guard var manual = project.manual else { return }
        // The layout keeps the manual items' order, leaving out skipped artwork.
        let shown = Set(layout.sheets.flatMap(\.items).map(\.artwork))
        let onSheet = manual.items.indices.filter { manual.items[$0].sheet == sheet && shown.contains(manual.items[$0].artwork) }
        guard index < onSheet.count else { return }
        let k = onSheet[index]
        let snap = { (v: Double) in (v * 2).rounded() / 2 }
        manual.items[k].x = min(max(0, snap(manual.items[k].x + delta.width)), max(0, geometry.width - item.w))
        manual.items[k].y = min(max(0, snap(manual.items[k].y + delta.height)), max(0, geometry.height - item.h))
        project.manual = manual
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
