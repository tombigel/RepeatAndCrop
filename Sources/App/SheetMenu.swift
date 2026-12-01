// The Sheet menu (mock artboard 3): orientation, favourite sizes first, the user's
// own sizes, every size one level down under "All sizes", then a custom size and a
// way to edit sizes in Settings.

import SwiftUI

struct SheetMenu: View {
    @Binding var project: Project
    @State private var presets = Presets(user: PresetsFile())
    @State private var showAll = false
    @State private var customOpen = false
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsView.tabKey) private var settingsTab = SettingsView.Tab.general.rawValue

    var body: some View {
        let list = presets.listSheets()
        let favourites = list.filter(\.favourite)
        let mine = list.filter { $0.custom && !$0.favourite }
        UnitsReader { units in
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Orientation")
                    Spacer()
                    Picker("Orientation", selection: $project.sheet.orientation) {
                        Text("Portrait").tag(Project.Orientation.portrait)
                        Text("Landscape").tag(Project.Orientation.landscape)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                MenuSeparator()
                if !favourites.isEmpty {
                    MenuHeader("Favourites")
                    ForEach(favourites, id: \.preset.name) { row($0.preset, favourite: true, units: units) }
                    MenuSeparator()
                }
                if !mine.isEmpty {
                    MenuHeader("My sizes")
                    ForEach(mine, id: \.preset.name) { row($0.preset, favourite: false, units: units) }
                    MenuSeparator()
                }
                MenuRow(action: { showAll.toggle() }) {
                    Text("All sizes")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .popover(isPresented: $showAll, arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(list, id: \.preset.name) { row($0.preset, favourite: $0.favourite, units: units) }
                    }
                    .padding(5)
                    .frame(width: 260)
                    .popoverSurface()
                }
                .accessibilityHint("Shows every sheet size")
                MenuSeparator()
                MenuRow(action: { customOpen.toggle() }) {
                    Text("Custom size…")
                    Spacer()
                    if project.sheet.size.preset == nil {
                        Text(units.format(project.sheet.size.w, project.sheet.size.h)).foregroundStyle(.secondary)
                    }
                }
                if customOpen {
                    CustomSheetSize(project: $project, presets: $presets)
                        .padding(.horizontal, 10).padding(.bottom, 8)
                }
                MenuRow(action: {
                    settingsTab = SettingsView.Tab.sizes.rawValue
                    openSettings()
                }) { Text("Edit sizes…") }
            }
            .padding(5)
        }
        .onAppear { presets = (try? PresetsStore.load()) ?? Presets(user: PresetsFile()) }
    }

    private func row(_ p: SheetPreset, favourite: Bool, units: Units) -> some View {
        let current = isCurrent(p)
        return MenuRow(action: { project.sheet.size = .init(w: p.w, h: p.h, preset: p.name) }, selected: current) {
            Image(systemName: "checkmark").font(.caption.weight(.semibold)).opacity(current ? 1 : 0).frame(width: 12)
            Text(p.name)
            Spacer()
            Text(units.format(p.w, p.h)).font(.callout).foregroundStyle(.secondary)
            Button {
                try? presets.setFavourite(.sheet, p.name, !favourite)
                try? PresetsStore.save(presets)
            } label: {
                Image(systemName: favourite ? "star.fill" : "star")
                    .foregroundStyle(favourite ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(favourite ? "Remove from favourites" : "Add to favourites")
            .accessibilityLabel(favourite ? "Remove \(p.name) from favourites" : "Add \(p.name) to favourites")
        }
        .accessibilityLabel("\(p.name), \(units.format(p.w, p.h))")
    }

    private func isCurrent(_ p: SheetPreset) -> Bool {
        let s = project.sheet.size
        return abs(min(s.w, s.h) - min(p.w, p.h)) < 0.01 && abs(max(s.w, s.h) - max(p.w, p.h)) < 0.01
    }
}

/// Width, height and an optional name to keep the size.
private struct CustomSheetSize: View {
    @Binding var project: Project
    @Binding var presets: Presets
    @State private var name = ""
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LengthField(title: "Width", mm: side(\.w), range: 1...5000)
            LengthField(title: "Height", mm: side(\.h), range: 1...5000)
            HStack {
                TextField("Name to keep it", text: $name)
                Button("Save") {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    let s = project.sheet.size
                    if (try? presets.add(sheet: .init(name: n, w: s.w, h: s.h))) != nil {
                        try? presets.setFavourite(.sheet, n, true)
                        try? PresetsStore.save(presets)
                        project.sheet.size.preset = n
                        name = ""
                        saved = true
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if saved { Text("Saved to your favourites.").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func side(_ key: WritableKeyPath<Project.Size, Double>) -> Binding<Double> {
        Binding(get: { project.sheet.size[keyPath: key] }, set: {
            project.sheet.size[keyPath: key] = $0
            project.sheet.size.preset = nil
        })
    }
}

// MARK: - Menu-style rows

struct MenuRow<Content: View>: View {
    var action: () -> Void
    var selected = false
    @ViewBuilder var content: () -> Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content() }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hovering ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MenuHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

struct MenuSeparator: View {
    var body: some View { Divider().padding(.vertical, 4).padding(.horizontal, 6) }
}

/// An artwork thumbnail for lists (decorative: the name next to it is read instead).
struct ArtworkThumb: View {
    let image: CGImage?
    var height: CGFloat = 22
    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "questionmark.square.dashed").foregroundStyle(.secondary)
            }
        }
        .frame(width: height * 1.6, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}
