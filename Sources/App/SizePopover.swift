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
                // The quickest way first: describe it, then the controls.
                if smartEnabled && SmartField.isAvailable {
                    SmartFieldSection(project: $project, sheets: sheetPresets, artwork: artworkPresets, units: units)
                } else {
                    PhraseFieldSection(project: $project, presets: artworkPresets, units: units)
                }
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
                        // Auto says what it does for this project, instead of a note under it.
                        Text(project.artwork.count > 1 ? "Auto (one of each)" : "Auto (fill the sheet)").tag(Project.CopiesMode.auto)
                        Text("Fill the sheet").tag(Project.CopiesMode.fill)
                        Text("Exact number").tag(Project.CopiesMode.exact)
                    }
                    .help("Auto fills the sheet with one artwork, and makes one of each with several.")
                    if project.copies.mode == .exact {
                        CountField(title: "Copies of each", value: $project.copies.n, range: 0...5000)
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
                    Toggle("Match artwork orientation", isOn: $project.matchArtworkOrientation)
                        .help(Self.turnToMatchHelp)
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
    static let turnToMatchHelp = "A portrait design in a landscape size, or the other way round, is turned so more of it shows."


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
    private var fit: Binding<Project.Fit> { $project.fitAll }
}

/// "Or type it": the fixed phrases, with suggestions.
private struct PhraseFieldSection: View {
    @Binding var project: Project
    let presets: [ArtworkPreset]
    let units: Units
    @State private var text = ""
    @State private var notUnderstood = false

    var body: some View {
        Section {
            TextField("Size and count", text: $text, prompt: Text("Type it: 85 × 55, 8 per sheet…"))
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
    /// What the model understood, waiting for Apply: the request and a line per change.
    @State private var pending: (request: JobRequest, changes: [String])?

    @FocusState private var focused: Bool

    var body: some View {
        Section {
            // A label row above the field: what it's for, that it's experimental, and (i) to learn more.
            HStack(spacing: 6) {
                AppleIntelligenceMark()
                Text("Describe the job")
                ExperimentalMark()
                Spacer()
                QuickTip(accessibilityLabel: "More about describing the job", arrowEdge: .trailing) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                } tip: {
                    SmartFieldNote()
                }
            }
            // The field gets the full width; bordered like a text field, with room for 3 lines.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField("Describe the job", text: $text, prompt: Text("40 cards on A4 with 3 mm bleed…"), axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .focused($focused)
                    .onSubmit { if let pending { apply(pending) } else { run() } }
                    .onChange(of: text) { pending = nil; result = nil }
                    .accessibilityLabel("Describe the whole job")
                if thinking { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(focused ? Color.accentColor.opacity(0.7) : Color(nsColor: .separatorColor), lineWidth: focused ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            if let pending {
                // Say what will change before changing anything, so a misunderstanding shows.
                VStack(alignment: .leading, spacing: 4) {
                    Text("This will change:").font(.callout.weight(.semibold))
                    ForEach(pending.changes, id: \.self) { line in
                        Label(line, systemImage: "checkmark").font(.callout).labelStyle(SmartChangeLabelStyle())
                    }
                    HStack {
                        Spacer()
                        Button("Cancel") { self.pending = nil; announce("Nothing changed.") }
                        Button("Apply") { apply(pending) }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 2)
                }
                .accessibilityElement(children: .contain)
            } else if let result {
                Text(result).font(.callout).foregroundStyle(failed ? .red : .secondary)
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
                    // Worked out on a copy: nothing changes until Apply.
                    var copy = project
                    let changes = request.apply(to: &copy, sheets: sheets, artwork: artwork, units: units)
                    if changes.isEmpty {
                        finish("Nothing to change was found in that. Try naming the setting, for example “3 mm bleed” or “A3 landscape”.", failed: true)
                    } else {
                        pending = (request, changes)
                        announce("This will change: " + changes.joined(separator: ", ") + ". Apply or Cancel.")
                    }
                } else {
                    finish("Apple Intelligence isn't available right now.", failed: true)
                }
            } catch {
                finish("That couldn't be read. Try saying it differently.", failed: true)
            }
            thinking = false
        }
    }

    private func apply(_ pending: (request: JobRequest, changes: [String])) {
        let changes = pending.request.apply(to: &project, sheets: sheets, artwork: artwork, units: units)
        self.pending = nil
        finish("Changed: " + changes.joined(separator: ", "), failed: false)
    }

    private func finish(_ message: String, failed: Bool) {
        let typed = text
        if !failed { text = "" }
        // Clearing the text clears the result (onChange); set it after.
        DispatchQueue.main.async {
            result = message
            self.failed = failed
            if failed { text = typed }
        }
        announce(message)
    }

    private func announce(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }
}

/// A short list line: a small checkmark, then the change.
private struct SmartChangeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            configuration.title
        }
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

/// The (i) popover by the smart field: what it does, where it runs, how to turn it off.
private struct SmartFieldNote: View {
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsView.tabKey) private var settingsTab = SettingsView.Tab.general.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                AppleIntelligenceMark()
                Text("Describe the job").font(.headline)
                ExperimentalMark(tip: false)
            }
            Text("Say the whole job in a sentence, like “40 business cards on A4 with 3 mm bleed and guillotine marks”. You'll see what will change before anything does.")
            Text("It runs on Apple Intelligence on this Mac; your words and artwork never leave it. It's experimental, so check what it fills in. You can turn it off in Settings.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Open Settings…") {
                    settingsTab = SettingsView.Tab.general.rawValue
                    openSettings()
                }
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 280)
        .padding(14)
    }
}

/// "Experimental" as a small purple flask; VoiceOver reads "Experimental", and so does its tip,
/// shown quickly on hover or on click.
struct ExperimentalMark: View {
    var tip = true

    var body: some View {
        if tip {
            QuickTip(accessibilityLabel: "Experimental", arrowEdge: .bottom) { flask } tip: {
                Text("Experimental").font(.callout).padding(.horizontal, 10).padding(.vertical, 6)
            }
        } else {
            flask.help("Experimental").accessibilityLabel("Experimental")
        }
    }

    private var flask: some View {
        Image(systemName: "flask.fill")
            .font(.caption)
            // System purple adapts to light, dark and Increase Contrast.
            .foregroundStyle(.purple)
    }
}

/// A small control whose tip opens in a popover a moment after the pointer rests on it (system
/// tooltips take over a second) and on click. It stays while the pointer is on the control or the
/// tip, so the tip's own buttons can be reached; a click keeps it open until the next click.
struct QuickTip<Label: View, Tip: View>: View {
    let accessibilityLabel: String
    var arrowEdge: Edge = .bottom
    @ViewBuilder let label: () -> Label
    @ViewBuilder let tip: () -> Tip

    @State private var shown = false
    @State private var pinned = false
    @State private var overLabel = false
    @State private var overTip = false
    @State private var timer: Task<Void, Never>?
    @State private var closedAt = Date.distantPast
    @State private var closedPinned = false

    var body: some View {
        Button {
            timer?.cancel()
            // A click on the control while the tip is open first closes the tip (a click outside
            // a popover does), then lands here. Opened by a click: this click closes it.
            // Opened by hover: this click keeps it open.
            let justClosed = Date().timeIntervalSince(closedAt) < 0.4
            if (shown && pinned) || (justClosed && closedPinned) {
                pinned = false
                shown = false
            } else {
                pinned = true
                shown = true
            }
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(accessibilityLabel)
        .onHover { overLabel = $0; update() }
        .popover(isPresented: Binding(get: { shown }, set: {
                     shown = $0
                     if !$0 { closedPinned = pinned; pinned = false; closedAt = Date() }
                 }),
                 arrowEdge: arrowEdge) {
            tip().onHover { overTip = $0; update() }
        }
    }

    private func update() {
        timer?.cancel()
        let over = overLabel || overTip
        guard over != shown, !pinned else { return }
        // Open after a short rest; close after a short grace, so moving onto the tip keeps it.
        timer = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(over ? 250 : 200))
            guard !Task.isCancelled, !pinned else { return }
            shown = overLabel || overTip
        }
    }
}
