// The Size and count popover: standard controls first, then a field to type it in.
// On Macs with Apple Intelligence the field is the experimental smart field (it can be
// turned off in Settings); elsewhere it reads the fixed phrases (SizePhrase).

import SwiftUI

struct SizePopover: View {
    @Binding var project: Project
    /// The first artwork, for "Artwork's shape".
    var firstArtwork: ArtworkInfo? = nil
    /// False when every artwork has its box's shape (Cover and Contain look the same).
    var fitMatters = true
    @AppStorage(SmartField.settingKey) private var smartEnabled = true
    @State private var artworkPresets: [ArtworkPreset] = []
    @State private var sheetPresets: [SheetPreset] = []

    var body: some View {
        UnitsReader { units in
            Form {
                Section("Size") {
                    Picker("Size by", selection: sizing) {
                        Text("Fixed size").tag(Project.Sizing.fixed)
                        Text("Number per sheet").tag(Project.Sizing.fitN)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    if project.grid.sizing == .fixed {
                        Picker("Preset", selection: preset) {
                            Text("Custom").tag("")
                            if ArtworkShape.aspect(firstArtwork) != nil {
                                Text("Artwork's shape").tag(Self.artworkShapeTag)
                            }
                            Divider()
                            ForEach(artworkPresets, id: \.name) { p in
                                Text("\(p.name) (\(units.format(p.w, p.h)))").tag(p.name)
                            }
                        }
                        SizeField(w: gridSize(\.w), h: gridSize(\.h))
                    } else {
                        CountField(title: "On each sheet", value: $project.grid.perSheet, range: 1...500)
                        Toggle("Never larger than a size", isOn: capped)
                        if project.grid.sizing == .fitNMax {
                            SizeField(title: "Largest size", w: $project.grid.w, h: $project.grid.h)
                        }
                    }
                }
                Section("Copies") {
                    Picker("Copies", selection: $project.copies.mode) {
                        Text("Auto").tag(Project.CopiesMode.auto)
                        Text("Fill the sheet").tag(Project.CopiesMode.fill)
                        Text("Exact number").tag(Project.CopiesMode.exact)
                    }
                    if project.copies.mode == .exact {
                        CountField(title: "Copies of each", value: $project.copies.n, range: 0...5000)
                    } else if project.copies.mode == .auto {
                        Text("Fills the sheet with one artwork; one of each with several.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Picker("Fit", selection: fit) {
                        Text("Cover").tag(Project.Fit.cover)
                        Text("Contain").tag(Project.Fit.contain)
                    }
                    .pickerStyle(.segmented)
                    if !fitMatters {
                        Text(ArtworkShape.sameShapeNote).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("Turn 90° when more fit", isOn: $project.grid.rotate)
                }
                if smartEnabled && SmartField.isAvailable {
                    SmartFieldSection(project: $project, sheets: sheetPresets, artwork: artworkPresets, units: units)
                } else {
                    PhraseFieldSection(project: $project, presets: artworkPresets, units: units)
                }
            }
            .popoverForm()
        }
        .onAppear {
            let all = (try? PresetsStore.load()) ?? Presets(user: PresetsFile())
            artworkPresets = all.listArtwork().map(\.preset)
            sheetPresets = all.listSheets().map(\.preset)
        }
    }

    private var sizing: Binding<Project.Sizing> {
        Binding(get: { project.grid.sizing == .fixed ? .fixed : .fitN }, set: { project.grid.sizing = $0 })
    }

    private var capped: Binding<Bool> {
        Binding(get: { project.grid.sizing == .fitNMax }, set: { project.grid.sizing = $0 ? .fitNMax : .fitN })
    }

    static let artworkShapeTag = "\u{1}artwork"

    private var preset: Binding<String> {
        Binding(get: { project.grid.preset ?? "" }, set: { name in
            if name == Self.artworkShapeTag, let info = firstArtwork {
                project.adoptShape(of: info)
                return
            }
            guard let p = artworkPresets.first(where: { $0.name == name }) else { project.grid.preset = nil; return }
            SizePhrase.apply(.size(w: p.w, h: p.h, preset: p.name, bleed: p.bleed, bleedModel: p.bleedModel), to: &project)
        })
    }

    private func gridSize(_ key: WritableKeyPath<Project.Grid, Double>) -> Binding<Double> {
        Binding(get: { project.grid[keyPath: key] }, set: {
            project.grid[keyPath: key] = $0
            project.grid.preset = nil
        })
    }

    /// Fit for every artwork at once (each can differ in the inspector).
    private var fit: Binding<Project.Fit> {
        Binding(get: { project.artwork.first?.fit ?? .cover }, set: { f in
            for i in project.artwork.indices { project.artwork[i].fit = f }
        })
    }
}

/// "Or type it": the fixed phrases, with suggestions.
private struct PhraseFieldSection: View {
    @Binding var project: Project
    let presets: [ArtworkPreset]
    let units: Units
    @State private var text = ""
    @State private var notUnderstood = false

    var body: some View {
        Section("Or type it") {
            TextField("Size and count", text: $text, prompt: Text("85 × 55, 8 per sheet, 40 copies…"))
                .labelsHidden()
                .onSubmit {
                    if let m = SizePhrase.parse(text, units: units, presets: presets) { take(m) } else {
                        notUnderstood = !text.isEmpty
                        if notUnderstood { AccessibilityNotification.Announcement("Not understood. Try 85 by 55, 8 per sheet, 40 copies or fill.").post() }
                    }
                }
                .onChange(of: text) { notUnderstood = false }
                .accessibilityLabel("Type size and count")
                .accessibilityHint("A size like 85 × 55, a count like 8 per sheet or 40 copies, fill, or a preset name.")
            if notUnderstood {
                Label("Not understood. Try 85 × 55, 8 per sheet, 40 copies or fill.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.primary)
            }
            if !text.isEmpty {
                ForEach(SizePhrase.suggestions(text, units: units, presets: presets)) { s in
                    Button { take(s.meaning) } label: {
                        HStack {
                            Text(s.title)
                            Spacer()
                            Text(s.detail).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(s.title), \(s.detail)")
                }
            }
        }
    }

    private func take(_ m: SizePhrase.Meaning) {
        SizePhrase.apply(m, to: &project)
        text = ""
    }
}

/// The experimental smart field: a sentence about the whole job.
private struct SmartFieldSection: View {
    @Binding var project: Project
    let sheets: [SheetPreset]
    let artwork: [ArtworkPreset]
    let units: Units
    @State private var text = ""
    @State private var thinking = false
    @State private var result: String?
    @State private var failed = false

    @FocusState private var focused: Bool

    var body: some View {
        Section {
            // Looks like a text field: bordered box, the Apple Intelligence mark inside
            // on the first line.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                AppleIntelligenceMark()
                TextField("Describe the job", text: $text, prompt: Text("50 business cards with 3 mm bleed on A4"), axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .focused($focused)
                    .onSubmit(run)
                    .accessibilityLabel("Describe the whole job")
                if thinking { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(focused ? Color.accentColor.opacity(0.7) : Color(nsColor: .separatorColor), lineWidth: focused ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            if let result {
                Text(result).font(.callout).foregroundStyle(failed ? .red : .secondary)
            }
            Text("Runs on this Mac with Apple Intelligence; nothing leaves it. Check what it fills in. You can turn it off in Settings.")
                .font(.caption).foregroundStyle(.secondary)
        } header: {
            HStack(spacing: 6) {
                Text("Describe it with Apple Intelligence")
                ExperimentalBadge()
            }
        }
    }

    private func run() {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !thinking else { return }
        // A short phrase the fixed parser knows needs no model.
        if let m = SizePhrase.parse(input, units: units, presets: artwork) {
            SizePhrase.apply(m, to: &project)
            finish("Changed: \(input)", failed: false)
            return
        }
        thinking = true
        result = nil
        Task {
            do {
                if let request = try await SmartField.interpret(input) {
                    let changes = request.apply(to: &project, sheets: sheets, artwork: artwork, units: units)
                    finish(changes.isEmpty ? "Nothing to change was found in that." : "Changed: " + changes.joined(separator: ", "),
                           failed: changes.isEmpty)
                } else {
                    finish("Apple Intelligence isn't available right now.", failed: true)
                }
            } catch {
                finish("That couldn't be read. Try saying it differently.", failed: true)
            }
            thinking = false
        }
    }

    private func finish(_ message: String, failed: Bool) {
        result = message
        self.failed = failed
        if !failed { text = "" }
        AccessibilityNotification.Announcement(message).post()
    }
}

/// Apple's Apple Intelligence symbol where the system has it, sparkles before that.
struct AppleIntelligenceMark: View {
    var body: some View {
        Group {
            if NSImage(systemSymbolName: "apple.intelligence", accessibilityDescription: nil) != nil {
                Image(systemName: "apple.intelligence").symbolRenderingMode(.multicolor)
            } else {
                Image(systemName: "sparkles")
                    .foregroundStyle(LinearGradient(colors: [.purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .accessibilityHidden(true)
    }
}

struct ExperimentalBadge: View {
    var body: some View {
        Text("EXPERIMENTAL")
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color(red: 0.42, green: 0.18, blue: 0.62), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(.white)
            .accessibilityLabel("Experimental")
    }
}
