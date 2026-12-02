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

    @State private var pinchBase: Double?
    @State private var handLast: CGSize?
    @State private var scrollMonitor: Any?

    var body: some View {
        let geometry = SheetGeometry(project)
        let count = max(1, layout.sheets.count)
        let index = min(workspace.sheetIndex, count - 1)

        GeometryReader { proxy in
            let room = CGSize(width: proxy.size.width - 64, height: proxy.size.height - bottomInset - 96)
            let fit = max(0.1, min(room.width / geometry.width, room.height / geometry.height))
            let scale = fit * workspace.zoom
            let size = CGSize(width: geometry.width * scale, height: geometry.height * scale)
            let zoomed = workspace.zoom > 1.001

            VStack(spacing: 12) {
                if !zoomed {
                    sheet(index: index, scale: scale, size: size, geometry: geometry)
                    pager(index: index, count: count)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height - bottomInset, alignment: .center)
            // Zoomed, the sheet fills the whole area and scrolls behind the floating bar.
            .overlay(alignment: .top) {
                if zoomed {
                    ScrollViewReader { reader in
                        ScrollView([.horizontal, .vertical]) {
                            sheet(index: index, scale: scale, size: size, geometry: geometry)
                                .padding(.horizontal, 48).padding(.top, 48).padding(.bottom, bottomInset + 48)
                                .background(FreeScrolling { workspace.scrollView = $0 })
                                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                        }
                        // Keyboard focus moving to an item off screen brings it into view.
                        .onChange(of: workspace.focusedItem) { _, id in
                            if let id { withAnimation(nil) { reader.scrollTo(id, anchor: .center) } }
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .onChange(of: fit, initial: true) { _, f in workspace.fitScale = f }
            // Layout ▸ Move Selected Item: the menu asks, the sheet moves it.
            .onChange(of: workspace.pendingNudge) { _, d in
                guard let d, let sel = workspace.selectedItem, sel.sheet < layout.sheets.count,
                      sel.index < layout.sheets[sel.sheet].items.count else { workspace.pendingNudge = nil; return }
                move(sheet: sel.sheet, index: sel.index, item: layout.sheets[sel.sheet].items[sel.index], by: d, geometry: geometry)
                workspace.pendingNudge = nil
            }
            // Hand tool: one layer over the whole canvas takes every click and drag, so
            // nothing on the sheet can be selected; dragging moves the zoomed sheet.
            .overlay {
                if workspace.tool == .hand {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                let last = handLast ?? .zero
                                workspace.pan(by: CGSize(width: v.translation.width - last.width, height: v.translation.height - last.height))
                                handLast = v.translation
                                NSCursor.closedHand.set()
                            }
                            .onEnded { _ in handLast = nil; NSCursor.openHand.set() })
                        .onContinuousHover { phase in
                            if case .active = phase { (handLast == nil ? NSCursor.openHand : NSCursor.closedHand).set() }
                            else { NSCursor.arrow.set() }
                        }
                        .accessibilityHidden(true)
                }
            }
            // The hand layer sits over the scroll view, so two-finger scrolling would stop
            // there: pass those events on to the scroll view.
            .onChange(of: workspace.tool, initial: true) { _, tool in
                if let m = scrollMonitor { NSEvent.removeMonitor(m); scrollMonitor = nil }
                guard tool == .hand else { return }
                let ws = workspace
                scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak ws] event in
                    guard let sv = ws?.scrollView, let window = sv.window, event.window === window,
                          sv.bounds.contains(sv.convert(event.locationInWindow, from: nil)) else { return event }
                    sv.scrollWheel(with: event)
                    return nil
                }
            }
            .onDisappear { if let m = scrollMonitor { NSEvent.removeMonitor(m); scrollMonitor = nil } }
            // Floats over the sheet like the bottom bar (above the hand layer).
            .overlay(alignment: .top) {
                if project.manual != nil { pinnedBanner.padding(.top, 14) }
            }
            .contentShape(Rectangle())
            // A click anywhere that isn't an item or a control (the paper, the canvas
            // around it) clears the selection. Items and buttons take their own clicks.
            .onTapGesture { workspace.selection = nil }
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        let base = pinchBase ?? workspace.zoom
                        pinchBase = base
                        workspace.zoom = min(Workspace.zoomRange.upperBound, max(Workspace.zoomRange.lowerBound, base * value.magnification))
                    }
                    .onEnded { _ in pinchBase = nil }
            )
        }
    }

    private func sheet(index: Int, scale: CGFloat, size: CGSize, geometry: SheetGeometry) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.white)
            Canvas { context, canvasSize in
                // The sheet's picture, then the marks on top in mm, at least one point
                // wide so thin marks show.
                if let picture = workspace.previewSheets[index] {
                    context.draw(Image(decorative: picture, scale: 1), in: CGRect(origin: .zero, size: canvasSize))
                }
                context.withCGContext { cg in
                    if let m = workspace.previewMarks, index < m.segments.count {
                        let k = canvasSize.width / geometry.width
                        cg.scaleBy(x: k, y: k)
                        PDFRenderer.strokeMarks(m.segments[index], m.style, colors: index < m.colors.count ? m.colors[index] : nil,
                                                minWidth: 1 / k, in: cg)
                    }
                }
            }
            .accessibilityHidden(true)
            // A sheet not drawn yet (just jumped to): a small spinner until its picture arrives.
            if (workspace.previewSheets[index] == nil && index < layout.sheets.count && !layout.sheets[index].items.isEmpty)
                || workspace.isChecking(project) {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(workspace.isChecking(project) ? "Reading artwork" : "Drawing sheet")
            }
            if index < layout.sheets.count {
                items(layout.sheets[index].items, sheet: index, scale: scale, geometry: geometry)
            }
        }
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sheet \(index + 1) of \(layout.sheets.count)")
    }

    private var pinnedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "pin.fill").foregroundStyle(.orange).accessibilityHidden(true)
            Text("Items are pinned where you put them.")
            Button("Back to automatic") { project.manual = nil }
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.floatingSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .floatingBorder(14)
        .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
    }

    private func items(_ items: [Layout.Item], sheet: Int, scale: CGFloat, geometry: SheetGeometry) -> some View {
        let names = Dictionary(project.artwork.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let movable = project.groups.isEmpty
        let units = Units.current
        return ForEach(Array(items.enumerated()), id: \.offset) { i, item in
            ItemButton(
                name: names[item.artwork] ?? "Artwork",
                label: "\(names[item.artwork] ?? "Artwork"), item \(i + 1) of \(items.count) on sheet \(sheet + 1)",
                position: "at \(units.format(item.x)) across, \(units.format(item.y)) down",
                movable: movable,
                selected: workspace.selection == item.artwork,
                pinned: project.manual != nil,
                dragging: drag?.index == i,
                frame: CGRect(x: item.x * scale, y: item.y * scale, width: item.w * scale, height: item.h * scale),
                offset: drag?.index == i ? drag!.offset : .zero,
                select: { workspace.selection = item.artwork; workspace.selectedItem = (sheet, i) },
                dragChanged: { drag = (i, $0) },
                dragEnded: { t in
                    drag = nil
                    move(sheet: sheet, index: i, item: item, by: CGSize(width: t.width / scale, height: t.height / scale), geometry: geometry)
                    workspace.selection = item.artwork
                },
                nudge: { move(sheet: sheet, index: i, item: item, by: $0, geometry: geometry) },
                focusChanged: { if $0 { workspace.focusedItem = "item-\(sheet)-\(i)"; workspace.selectedItem = (sheet, i) } }
            )
            .id("item-\(sheet)-\(i)")
        }
    }

    /// Pins the layout if needed, then moves one item by `delta` mm, snapped to 0.5 mm and
    /// kept on the sheet.
    private func move(sheet: Int, index: Int, item: Layout.Item, by delta: CGSize, geometry: SheetGeometry) {
        guard abs(delta.width) > 0.01 || abs(delta.height) > 0.01 else { return }
        // Placing by hand works on one layout only (page groups lay out each group).
        guard project.groups.isEmpty else { return }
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

    /// "Sheet 3 of 4 · Stickers" with page groups, else "Sheet 1 of 2 · 18 copies".
    private func pagerText(index: Int, count: Int, copies: Int) -> String {
        if index < layout.sheets.count, let g = layout.sheets[index].group {
            let onSheet = layout.sheets[index].items.count
            return "Sheet \(index + 1) of \(count) · \(project.groupLabel(g, units: Units.current)) · \(onSheet) \(onSheet == 1 ? "copy" : "copies")"
        }
        return "Sheet \(index + 1) of \(count) · \(copies) \(copies == 1 ? "copy" : "copies")"
    }

    private func pager(index: Int, count: Int) -> some View {
        let copies = layout.sheets.reduce(0) { $0 + $1.items.count }
        return HStack(spacing: 10) {
            Button { workspace.sheetIndex = index - 1 } label: { Image(systemName: "chevron.left").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .disabled(index == 0)
                .accessibilityLabel("Previous sheet")
            Text(pagerText(index: index, count: count, copies: copies))
                .font(.callout)
                .foregroundStyle(.primary.opacity(0.85))
                .monospacedDigit()
            Button { workspace.sheetIndex = index + 1 } label: { Image(systemName: "chevron.right").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .disabled(index >= count - 1)
                .accessibilityLabel("Next sheet")
        }
        .buttonStyle(.borderless)
    }
}

/// One item on the sheet: click to select, drag or arrow keys to move (pins the layout).
private struct ItemButton: View {
    let name: String
    let label: String
    /// "at 12 mm across, 40 mm down", for VoiceOver.
    let position: String
    /// False with page groups (placing by hand is off then).
    let movable: Bool
    let selected: Bool
    let pinned: Bool
    let dragging: Bool
    let frame: CGRect
    let offset: CGSize
    let select: () -> Void
    let dragChanged: (CGSize) -> Void
    let dragEnded: (CGSize) -> Void
    let nudge: (CGSize) -> Void
    let focusChanged: (Bool) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: select) {
            Rectangle()
                .fill(Color.accentColor.opacity(dragging ? 0.12 : 0))
                .contentShape(Rectangle())
                .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: selected || dragging ? 2.5 : 0))
                // Keyboard focus: its own ring outside the item (white, then the accent), shown
                // whether or not the item is selected, so the focused copy is always clear.
                .overlay(ZStack {
                    Rectangle().strokeBorder(Color.white, lineWidth: 3).padding(-5)
                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-4.5)
                }.opacity(focused ? 1 : 0))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focused)
        .onChange(of: focused) { _, f in focusChanged(f) }
        .frame(width: frame.width, height: frame.height)
        // Placed by padding (a real layout position, so scrolling to it works), moved
        // by the drag offset while dragging.
        .offset(x: offset.width, y: offset.height)
        .padding(.leading, max(0, frame.minX))
        .padding(.top, max(0, frame.minY))
        .highPriorityGesture(
            DragGesture(minimumDistance: 4)
                .onChanged { dragChanged($0.translation) }
                .onEnded { dragEnded($0.translation) }
        )
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]) { press in
            guard movable else { return .ignored }
            let d: CGFloat = press.modifiers.contains(.shift) ? 10 : 1
            switch press.key {
            case .leftArrow: nudge(CGSize(width: -d, height: 0))
            case .rightArrow: nudge(CGSize(width: d, height: 0))
            case .upArrow: nudge(CGSize(width: 0, height: -d))
            default: nudge(CGSize(width: 0, height: d))
            }
            return .handled
        }
        .accessibilityLabel(label)
        .accessibilityValue(pinned ? "\(position), pinned" : position)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .modifier(MoveActions(enabled: movable, nudge: { d in
            nudge(d)
            AccessibilityNotification.Announcement("Moved \(d.width < 0 ? "left" : d.width > 0 ? "right" : d.height < 0 ? "up" : "down")").post()
        }))
        .help(movable ? "\(name): drag or use the arrow keys to move it" : name)
    }
}

/// Two-finger scrolling in any direction when zoomed: AppKit's scroll views lock to the
/// main axis of a gesture by default (`usesPredominantAxisScrolling`).
private struct FreeScrolling: NSViewRepresentable {
    var found: (NSScrollView) -> Void = { _ in }
    func makeNSView(context: Context) -> NSView { let f = Finder(); f.found = found; return f }
    func updateNSView(_ view: NSView, context: Context) { (view as? Finder)?.apply() }

    final class Finder: NSView {
        var found: (NSScrollView) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            guard let sv = enclosingScrollView else { return }
            sv.usesPredominantAxisScrolling = false
            found(sv)
        }
    }
}

/// VoiceOver's Move actions, only when items can be moved.
private struct MoveActions: ViewModifier {
    let enabled: Bool
    let nudge: (CGSize) -> Void
    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: "Move left") { nudge(CGSize(width: -1, height: 0)) }
                .accessibilityAction(named: "Move right") { nudge(CGSize(width: 1, height: 0)) }
                .accessibilityAction(named: "Move up") { nudge(CGSize(width: 0, height: -1)) }
                .accessibilityAction(named: "Move down") { nudge(CGSize(width: 0, height: 1)) }
        } else {
            content
        }
    }
}
