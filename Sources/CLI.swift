// Command-line interface (spec/SPEC.md §10). Same grammar as the web implementation's CLI.

import Foundation

enum CLI {
    /// Names under which the binary acts as the CLI even without arguments.
    static let commandNames: Set<String> = ["repeatcrop", "rnc"]

    static let usage = """
    usage: repeatcrop ART... [options] -o sheet.pdf
           repeatcrop --project job.repeatcrop.json [options] -o sheet.pdf

      --sheet A4|210x297     --landscape       --margin 10     --gap 4[,4]   --no-center
      --size 85x55 | --per-sheet 8 [--max 85x55]
      --bleed 3 [--bleed-around] [--bleed-proportional]   --no-rotate   --fit cover|contain
      --turn 0|90|180|270    turn every artwork clockwise (a sideways photo)
      --no-auto-turn         don't turn artwork whose shape doesn't match its box
                             bleed is inside --size unless --bleed-around adds it outside
      --copies auto|fill|N   N copies of each artwork
      --marks outer,inner|none   --mark-style item|edge   --mark-offset 2
                             outer: corner marks (item) or page-edge marks for a guillotine (edge)
                             inner: crosses where items meet
      --mark-length 5   --cross-size 6   --mark-weight 0.25   --mark-color '#000'|auto
      --mark-outline          --background '#RRGGBB'|none
      --layout NAME          start from a layout preset
      --format pdf|pdf-small|png|jpeg|tiff   --dpi 300
                             output format (images: one per sheet, numbered)
      --layout-json          print the Layout as JSON instead of writing a PDF
      --marks-json           print the crop-mark segments as JSON
      --save-project FILE    write the effective project file
      --strict               treat warnings as errors
      --validate FILE        check a project file and exit
      --version | --help

    repeatcrop presets list [sheets|artwork|layouts]
    repeatcrop presets add sheet "My card stock" 230x330
    repeatcrop presets add artwork "Round sticker 60" 60x60 [--bleed 2] [--bleed-around]
    repeatcrop presets delete sheet|artwork NAME
    repeatcrop presets hide|show sheet|artwork NAME
    repeatcrop presets favorite|unfavorite sheet|artwork NAME
    repeatcrop presets list layouts
    repeatcrop presets add layout NAME [layout options | --project FILE]
    repeatcrop presets delete layout NAME
    repeatcrop presets default layout NAME
    repeatcrop presets export [FILE]
    repeatcrop presets import FILE [--replace]

    repeatcrop skill [install|uninstall] [--claude] [--codex] [--project [DIR]]
                             the skill that teaches AI agents (Claude Code, Codex) this command

    Lengths are mm unless they end in "in" (3.5in, 3.5x2in).
    Exit codes: 0 done, 1 warnings with --strict, 2 invalid input or failure.
    Docs: https://crop.tombigel.com/docs.html#command-line
    With AI agents: https://crop.tombigel.com/docs.html#agents
    """

    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    static func run(_ args: [String]) -> Int32 {
        do {
            guard let first = args.first else {
                print(usage)
                return 0
            }
            switch first {
            case "--help", "-h":
                print(usage)
                return 0
            case "--version":
                print("repeatcrop \(AppVersion.string) (API \(Project.supportedAPIMajor).x)")
                return 0
            case "--validate":
                guard args.count == 2 else { throw Failure("--validate takes one file") }
                return validate(path: args[1])
            case "presets":
                return try PresetsCommand.run(Array(args.dropFirst()))
            case "skill":
                return try SkillCommand.run(Array(args.dropFirst()))
            default:
                return try LayoutCommand.run(args)
            }
        } catch let failure as Failure {
            return fail(failure.message)
        } catch {
            return fail(error.localizedDescription)
        }
    }

    static func validate(path: String) -> Int32 {
        do {
            let project = try Project.load(from: URL(fileURLWithPath: path))
            print("✓ \(path): valid, \(project.artwork.count) artwork(s)")
            return 0
        } catch {
            return fail("\(path): \(error.localizedDescription)")
        }
    }

    @discardableResult
    static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("repeatcrop: \(message)\n".utf8))
        return 2
    }

    static func warn(_ message: String) {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }

    static func json<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)) ?? Data()
    }
}

// MARK: - Values (§10 "Values")

enum CLIValue {
    private static let number = #"([0-9]+(?:\.[0-9]+)?|\.[0-9]+)"#

    private static func match(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: "^" + pattern + "$", options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    private static func factor(_ unit: String) -> Double { unit.lowercased() == "in" ? 25.4 : 1 }

    static func length(_ s: String, _ option: String) throws -> Double {
        guard let g = match(s.trimmingCharacters(in: .whitespaces), number + "(mm|in)?"), let v = Double(g[1]) else {
            throw CLI.Failure("\(option): '\(s)' is not a length (like 3, 3mm or 0.125in)")
        }
        return v * factor(g[2])
    }

    /// `WxH[unit]`, or nil when the text is not a size (it may be a preset name).
    static func size(_ s: String) -> (w: Double, h: Double)? {
        guard let g = match(s.trimmingCharacters(in: .whitespaces), number + "\\s*[x×]\\s*" + number + "(mm|in)?"),
              let w = Double(g[1]), let h = Double(g[2]) else { return nil }
        return (w * factor(g[3]), h * factor(g[3]))
    }

    static func color(_ s: String, option: String = "--mark-color") throws -> String {
        if match(s, "#[0-9a-f]{6}") != nil { return s.uppercased() }
        if match(s, "#[0-9a-f]{3}") != nil {
            return "#" + s.dropFirst().map { "\($0)\($0)" }.joined().uppercased()
        }
        throw CLI.Failure("\(option): '\(s)' is not #RGB or #RRGGBB")
    }
}

// MARK: - Layout command

enum LayoutCommand {
    struct Options {
        var projectPath: String?
        var layoutName: String?
        var art: [String] = []
        var sheet: String?
        var landscape = false
        var margin: Double?
        var gap: (Double, Double)?
        var noCenter = false
        var size: String?
        var perSheet: Int?
        var max: String?
        var bleed: Double?
        var bleedAround = false
        var bleedProportional = false
        var noRotate = false
        var noAutoTurn = false
        var fit: Project.Fit?
        var turn: Int?
        var copies: String?
        var marks: String?
        var markStyle: Project.MarkStyle?
        var markOffset: Double?
        var markLength: Double?
        var crossSize: Double?
        var markWeight: Double?
        var markColor: String?
        var markOutline = false
        var background: String??
        var layoutJSON = false
        var marksJSON = false
        var savePath: String?
        var strict = false
        var output: String?
        var format: OutputFormat = .pdf
        var dpi = 300
    }

    /// `forPreset`: options for `presets add layout`: no artwork or output, and only
    /// options that set layout fields.
    static func parse(_ args: [String], forPreset: Bool = false) throws -> Options {
        var o = Options()
        var i = 0
        func value(_ option: String) throws -> String {
            i += 1
            guard i < args.count else { throw CLI.Failure("\(option) needs a value") }
            return args[i]
        }
        while i < args.count {
            let a = args[i]
            switch a {
            case "--project": o.projectPath = try value(a)
            case "--layout": o.layoutName = try value(a)
            case "--sheet": o.sheet = try value(a)
            case "--landscape": o.landscape = true
            case "--margin": o.margin = try CLIValue.length(try value(a), a)
            case "--gap":
                let parts = try value(a).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard (1...2).contains(parts.count) else { throw CLI.Failure("--gap takes X or X,Y") }
                let x = try CLIValue.length(parts[0], a)
                o.gap = (x, parts.count == 2 ? try CLIValue.length(parts[1], a) : x)
            case "--no-center": o.noCenter = true
            case "--size": o.size = try value(a)
            case "--per-sheet":
                let v = try value(a)
                guard let n = Int(v), n >= 1, n <= LayoutEngine.maxItems else { throw CLI.Failure("--per-sheet takes a whole number from 1 to \(LayoutEngine.maxItems)") }
                o.perSheet = n
            case "--max": o.max = try value(a)
            case "--bleed": o.bleed = try CLIValue.length(try value(a), a)
            case "--bleed-around": o.bleedAround = true
            case "--bleed-proportional": o.bleedProportional = true
            case "--no-rotate": o.noRotate = true
            case "--no-auto-turn": o.noAutoTurn = true
            case "--fit":
                guard let f = Project.Fit(rawValue: try value(a)) else { throw CLI.Failure("--fit takes cover or contain") }
                o.fit = f
            case "--turn":
                guard let t = Int(try value(a)), [0, 90, 180, 270].contains(t) else { throw CLI.Failure("--turn takes 0, 90, 180 or 270") }
                o.turn = t
            case "--copies": o.copies = try value(a)
            case "--marks": o.marks = try value(a)
            case "--mark-style":
                guard let s = Project.MarkStyle(rawValue: try value(a)) else { throw CLI.Failure("--mark-style takes item or edge") }
                o.markStyle = s
            case "--mark-offset": o.markOffset = try CLIValue.length(try value(a), a)
            case "--mark-length": o.markLength = try CLIValue.length(try value(a), a)
            case "--cross-size": o.crossSize = try CLIValue.length(try value(a), a)
            case "--mark-weight":
                guard let w = Double(try value(a)) else { throw CLI.Failure("--mark-weight takes a number of points") }
                o.markWeight = w
            case "--mark-color":
                let v = try value(a)
                o.markColor = v.lowercased() == "auto" ? "auto" : try CLIValue.color(v)
            case "--mark-outline": o.markOutline = true
            case "--background":
                let v = try value(a)
                o.background = v.lowercased() == "none" ? .some(nil) : .some(try CLIValue.color(v, option: "--background"))
            case "--layout-json": o.layoutJSON = true
            case "--marks-json": o.marksJSON = true
            case "--save-project": o.savePath = try value(a)
            case "--strict": o.strict = true
            case "-o", "--output": o.output = try value(a)
            case "--format":
                let v = try value(a)
                guard let f = OutputFormat(rawValue: v.lowercased()) else { throw CLI.Failure("--format takes pdf, pdf-small, png, jpeg or tiff") }
                o.format = f
            case "--dpi":
                guard let d = Int(try value(a)), OutputFormat.dpiRange.contains(d) else { throw CLI.Failure("--dpi takes a whole number from 72 to 1200") }
                o.dpi = d
            default:
                if a.hasPrefix("-") && a.count > 1 { throw CLI.Failure("unknown option '\(a)'; run repeatcrop --help") }
                o.art.append(a)
            }
            i += 1
        }
        if forPreset {
            if !o.art.isEmpty { throw CLI.Failure("unexpected '\(o.art[0])'") }
            if o.fit != nil || o.turn != nil || o.layoutJSON || o.marksJSON || o.savePath != nil || o.strict || o.output != nil
                || o.format != .pdf || o.dpi != 300 {
                throw CLI.Failure("a layout holds the sheet, spacing, size, copies and marks only")
            }
            if o.perSheet != nil && o.max == nil { throw CLI.Failure("--per-sheet in a layout needs --max") }
            if o.size != nil && o.perSheet != nil { throw CLI.Failure("--size and --per-sheet can't be used together") }
            if o.bleedAround && o.bleed == nil { throw CLI.Failure("--bleed-around needs --bleed") }
            return o
        }
        if o.projectPath != nil && !o.art.isEmpty { throw CLI.Failure("give artwork files or --project, not both") }
        if o.projectPath == nil && o.art.isEmpty { throw CLI.Failure("no artwork given; run repeatcrop --help") }
        if o.size != nil && o.perSheet != nil { throw CLI.Failure("--size and --per-sheet can't be used together") }
        if o.max != nil && o.perSheet == nil { throw CLI.Failure("--max needs --per-sheet") }
        if o.bleedAround && o.bleed == nil { throw CLI.Failure("--bleed-around needs --bleed") }
        if o.layoutJSON && o.marksJSON { throw CLI.Failure("give --layout-json or --marks-json, not both") }
        if (o.layoutJSON || o.marksJSON) && o.output != nil { throw CLI.Failure("--layout-json and --marks-json print to stdout; drop -o") }
        if !o.layoutJSON && !o.marksJSON && o.output == nil { throw CLI.Failure("no output: give -o sheet.pdf, --layout-json or --marks-json") }
        return o
    }

    /// The defaults of §10 for a project built from artwork files.
    static func defaultProject(art: [String]) -> Project {
        Project(
            apiVersion: "1.0",
            sheet: .init(size: .init(w: 210, h: 297, preset: "A4"), orientation: .portrait, margin: 10),
            spacing: .init(gapX: 4, gapY: 4, center: true),
            grid: .init(sizing: .fixed, w: 85, h: 55, preset: nil, perSheet: 8, bleed: 0, bleedModel: .inside, rotate: true),
            copies: .init(mode: .auto, n: 1),
            marks: .init(outer: .init(enabled: true, style: .item, offset: 2, length: 5),
                         inner: .init(enabled: false, size: 6), weight: 0.25, color: "#000000", outline: false),
            artwork: art.enumerated().map { i, path in
                let name = URL(fileURLWithPath: path).lastPathComponent
                return .init(id: "a\(i + 1)", name: String(name.prefix(256)), source: .init(path: name), fit: .cover, override: nil)
            },
            manual: nil)
    }

    static func run(_ args: [String]) throws -> Int32 {
        let o = try parse(args)
        let presets = try PresetsStore.load()

        // Start: the project file or the defaults.
        var project: Project
        var projectFolder: URL?
        var explicit: [String: URL] = [:]
        var archive: [String: Data] = [:]
        if let path = o.projectPath {
            let url = URL(fileURLWithPath: path)
            (project, archive) = try Project.loadWithEntries(from: url)
            projectFolder = url.deletingLastPathComponent()
        } else {
            project = defaultProject(art: o.art)
            for (i, path) in o.art.enumerated() { explicit["a\(i + 1)"] = URL(fileURLWithPath: path) }
        }

        // A layout preset first (§10 Layouts), then the options.
        if let name = o.layoutName {
            guard let l = presets.layout(named: name) else { throw CLI.Failure("--layout: no layout named '\(name)'") }
            project = Presets.apply(l.layout, to: project)
        }
        try applyOptions(o, to: &project, presets: presets)
        if let f = o.fit { for i in project.artwork.indices { project.artwork[i].fit = f } }
        if let t = o.turn { for i in project.artwork.indices { project.artwork[i].turn = t == 0 ? nil : t } }

        // Inspect every artwork (§5).
        var infos: [ArtworkInfo] = []
        var sources: [String: Data] = [:]
        for art in project.artwork {
            if let data = ArtworkLoader.data(for: art, projectFolder: projectFolder, explicit: explicit, archive: archive),
               let info = Inspector.inspect(data: data, id: art.id, page: art.source.page ?? 1) {
                infos.append(info)
                sources[art.id] = data
            }
        }

        if let n = o.perSheet {
            project.grid.perSheet = n
            project.grid.preset = nil
            if let m = o.max {
                guard let size = CLIValue.size(m) ?? presets.artwork(named: m).map({ ($0.w, $0.h) }) else {
                    throw CLI.Failure("--max: no size or artwork preset '\(m)'")
                }
                (project.grid.sizing, project.grid.w, project.grid.h) = (.fitNMax, size.0, size.1)
            } else {
                guard let first = project.artwork.first, let info = infos.first(where: { $0.id == first.id }) else {
                    throw CLI.Failure("--per-sheet without --max takes its shape from the first artwork, which could not be read")
                }
                var natural: (Double, Double)
                switch info.kind {
                case .vector: natural = (info.pageWidth ?? 0, info.pageHeight ?? 0)
                case .raster: natural = ((info.pixelWidth ?? 0) * 25.4 / 300, (info.pixelHeight ?? 0) * 25.4 / 300)
                }
                if first.isTurnedSideways { natural = (natural.1, natural.0) }
                (project.grid.sizing, project.grid.w, project.grid.h) = (.fitN, natural.0, natural.1)
            }
        }

        let problems = project.validationErrors()
        guard problems.isEmpty else { throw CLI.Failure(problems.joined(separator: "; ")) }

        var layout = LayoutEngine.layout(project, infos: infos)
        let marks = MarksEngine.marks(project, layout: layout)
        var pdf: Data?
        if !o.layoutJSON && !o.marksJSON {
            let result = PDFRenderer.render(project, layout: layout, marks: marks, sources: sources)
            for id in result.failed where !layout.warnings.contains(.init(code: .loadFailed, artwork: id)) {
                layout.warnings.append(.init(code: .loadFailed, artwork: id))
            }
            guard !result.pdf.isEmpty else { throw CLI.Failure("could not create the PDF") }
            pdf = result.pdf
        }
        for w in layout.warnings {
            CLI.warn("warning: \(w.code.rawValue)" + (w.artwork.map { " (\($0))" } ?? ""))
        }
        if o.strict && !layout.warnings.isEmpty { return 1 }

        if let savePath = o.savePath {
            let url = URL(fileURLWithPath: savePath)
            if url.pathExtension.lowercased() == "repeatcrop" {
                // A package with every artwork embedded (§10).
                let (packed, entries) = ProjectPackage.embed(project, bytes: { sources[$0.id] }, isLinked: { _ in false })
                try ProjectPackage.write(project: packed, entries: entries).write(to: url, options: .atomic)
            } else {
                try save(project, to: url, projectFolder: projectFolder, explicit: explicit)
            }
        }
        if o.layoutJSON {
            FileHandle.standardOutput.write(CLI.json(layout) + Data("\n".utf8))
        } else if o.marksJSON {
            FileHandle.standardOutput.write(CLI.json(marks) + Data("\n".utf8))
        } else if let output = o.output, let pdf {
            let url = URL(fileURLWithPath: output)
            do {
                if o.format == .pdf {
                    try pdf.write(to: url, options: .atomic)
                } else {
                    try OutputFormat.write(o.format, dpi: o.dpi, project: project, layout: layout, marks: marks, sources: sources, to: url)
                }
            } catch {
                throw CLI.Failure("can't write \(output): \(error.localizedDescription)")
            }
        }
        return 0
    }

    /// The options that set layout fields (sheet, spacing, size, copies, marks).
    static func applyOptions(_ o: Options, to project: inout Project, presets: Presets) throws {
        if let s = o.sheet {
            if let size = CLIValue.size(s) {
                project.sheet.size = .init(w: size.w, h: size.h, preset: nil)
            } else if let p = presets.sheet(named: s) {
                project.sheet.size = .init(w: p.w, h: p.h, preset: p.name)
            } else { throw CLI.Failure("--sheet: no size or sheet preset '\(s)'") }
        }
        if o.landscape { project.sheet.orientation = .landscape }
        if let m = o.margin { project.sheet.margin = m }
        if let (x, y) = o.gap { (project.spacing.gapX, project.spacing.gapY) = (x, y) }
        if o.noCenter { project.spacing.center = false }
        if let s = o.size {
            project.grid.sizing = .fixed
            if let size = CLIValue.size(s) {
                (project.grid.w, project.grid.h, project.grid.preset) = (size.w, size.h, nil)
            } else if let p = presets.artwork(named: s) {
                (project.grid.w, project.grid.h, project.grid.preset) = (p.w, p.h, p.name)
                if o.bleed == nil, let b = p.bleed {
                    project.grid.bleed = b
                    project.grid.bleedModel = p.bleedModel ?? .inside
                }
            } else { throw CLI.Failure("--size: no size or artwork preset '\(s)'") }
        }
        if let b = o.bleed {
            project.grid.bleed = b
            project.grid.bleedModel = o.bleedAround ? .around : .inside
        }
        if o.bleedProportional { project.grid.bleedProportional = true }
        if o.noRotate { project.grid.rotate = false }
        if o.noAutoTurn { project.grid.autoTurn = false }
        if let c = o.copies {
            switch c {
            case "auto": project.copies.mode = .auto
            case "fill": project.copies.mode = .fill
            default:
                guard let n = Int(c), n >= 0, n <= LayoutEngine.maxItems else { throw CLI.Failure("--copies takes auto, fill or a number") }
                project.copies = .init(mode: .exact, n: n)
            }
        }
        if let m = o.marks {
            let parts = Set(m.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            guard parts == ["none"] || (!parts.isEmpty && parts.isSubset(of: ["outer", "inner"])) else {
                throw CLI.Failure("--marks takes outer, inner, outer,inner or none")
            }
            project.marks.outer.enabled = parts.contains("outer")
            project.marks.inner.enabled = parts.contains("inner")
        }
        if let s = o.markStyle { project.marks.outer.style = s }
        if let v = o.markOffset { project.marks.outer.offset = v }
        if let v = o.markLength { project.marks.outer.length = v }
        if let v = o.crossSize { project.marks.inner.size = v }
        if let v = o.markWeight { project.marks.weight = v }
        if let v = o.markColor { project.marks.color = v }
        if let v = o.background { project.sheet.background = v }
        if o.markOutline { project.marks.outline = true }
    }

    /// `--save-project`: artwork paths relative to the file's folder; an artwork outside it is an error.
    static func save(_ project: Project, to url: URL, projectFolder: URL?, explicit: [String: URL]) throws {
        var out = project
        let folder = url.deletingLastPathComponent()
        for i in out.artwork.indices where out.artwork[i].source.data == nil {
            let art = out.artwork[i]
            let file = explicit[art.id] ?? projectFolder.flatMap { ArtworkLoader.resolve(art.source.path ?? "", in: $0) }
            guard let file, let rel = ArtworkLoader.relativePath(of: file, to: folder) else {
                throw CLI.Failure("--save-project: \(art.name) is outside \(folder.path); save the project next to the artwork or in a folder above it")
            }
            out.artwork[i].source.path = rel
        }
        try CLI.json(out).write(to: url, options: .atomic)
    }
}

// MARK: - Presets commands (§10, §11)

enum PresetsCommand {
    static func kind(_ s: String?) throws -> PresetKind {
        switch s {
        case "sheet", "sheets": return .sheet
        case "artwork": return .artwork
        default: throw CLI.Failure("say sheet or artwork")
        }
    }

    static func format(_ v: Double) -> String {
        let r = roundMM(v)
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    static func run(_ args: [String]) throws -> Int32 {
        var presets = try PresetsStore.load()
        let command = args.first ?? ""
        let rest = Array(args.dropFirst())
        switch command {
        case "list" where rest == ["layouts"] || rest == ["layout"]:
            print(presets.listLayouts().map { $0.preset.name + ($0.isDefault ? "\tdefault" : "") }.joined(separator: "\n"))
            return 0

        case "add" where rest.first == "layout":
            guard rest.count >= 2 else { throw CLI.Failure("presets add layout NAME [layout options | --project FILE]") }
            let o = try LayoutCommand.parse(Array(rest.dropFirst(2)), forPreset: true)
            var project = LayoutCommand.defaultProject(art: [])
            if let path = o.projectPath {
                project = try Project.loadWithEntries(from: URL(fileURLWithPath: path)).0
            }
            if let name = o.layoutName {
                guard let l = presets.layout(named: name) else { throw CLI.Failure("--layout: no layout named '\(name)'") }
                project = Presets.apply(l.layout, to: project)
            }
            try LayoutCommand.applyOptions(o, to: &project, presets: presets)
            if let n = o.perSheet, let m = o.max {
                guard let size = CLIValue.size(m) ?? presets.artwork(named: m).map({ ($0.w, $0.h) }) else {
                    throw CLI.Failure("--max: no size or artwork preset '\(m)'")
                }
                (project.grid.sizing, project.grid.perSheet, project.grid.preset, project.grid.w, project.grid.h) = (.fitNMax, n, nil, size.0, size.1)
            }
            try presets.saveLayout(.init(name: rest[1], layout: LayoutSettings(project)))

        case "delete" where rest.first == "layout":
            guard rest.count == 2 else { throw CLI.Failure("presets delete layout NAME") }
            try presets.deleteLayout(rest[1])

        case "default":
            guard rest.count == 2, rest[0] == "layout" else { throw CLI.Failure("presets default layout NAME") }
            try presets.setDefaultLayout(rest[1])

        case "list":
            guard rest.count <= 1 else { throw CLI.Failure("presets list takes sheets, artwork or layouts") }
            let which = try rest.first.map { try kind($0) }
            var lines: [String] = []
            if which != .artwork {
                lines += presets.listSheets().map { "\($0.preset.name)\t\(format($0.preset.w))x\(format($0.preset.h))" + ($0.favorite ? "\tfavorite" : "") }
            }
            if which != .sheet {
                lines += presets.listArtwork().map { item in
                    let p = item.preset
                    var line = "\(p.name)\t\(format(p.w))x\(format(p.h))"
                    if let b = p.bleed, b > 0 { line += "\tbleed \(format(b))" }
                    if p.bleedModel == .around { line += "\taround" }
                    if item.favorite { line += "\tfavorite" }
                    return line
                }
            }
            print(lines.joined(separator: "\n"))
            return 0

        case "add":
            guard rest.count >= 3 else { throw CLI.Failure("presets add sheet|artwork NAME WxH") }
            let k = try kind(rest[0])
            let name = rest[1]
            guard let size = CLIValue.size(rest[2]) else { throw CLI.Failure("'\(rest[2])' is not a size like 85x55") }
            var bleed: Double?
            var around = false
            var i = 3
            while i < rest.count {
                switch rest[i] {
                case "--bleed" where k == .artwork && i + 1 < rest.count:
                    bleed = try CLIValue.length(rest[i + 1], "--bleed"); i += 1
                case "--bleed-around" where k == .artwork: around = true
                default: throw CLI.Failure("unexpected '\(rest[i])'")
                }
                i += 1
            }
            if around && bleed == nil { throw CLI.Failure("--bleed-around needs --bleed") }
            if k == .sheet {
                try presets.add(sheet: .init(name: name, w: size.w, h: size.h))
            } else {
                try presets.add(artwork: .init(name: name, w: size.w, h: size.h, bleed: bleed, bleedModel: bleed == nil ? nil : (around ? .around : .inside)))
            }

        case "delete", "hide", "show":
            guard rest.count == 2 else { throw CLI.Failure("presets \(command) sheet|artwork NAME") }
            let k = try kind(rest[0])
            if command == "delete" { try presets.delete(k, rest[1]) } else { try presets.setHidden(k, rest[1], command == "hide") }

        case "favorite", "unfavorite":
            guard rest.count == 2 else { throw CLI.Failure("presets \(command) sheet|artwork NAME") }
            try presets.setFavorite(try kind(rest[0]), rest[1], command == "favorite")

        case "export":
            guard rest.count <= 1 else { throw CLI.Failure("presets export [FILE]") }
            let data = presets.user.encoded()
            if let path = rest.first { try data.write(to: URL(fileURLWithPath: path), options: .atomic) } else {
                FileHandle.standardOutput.write(data + Data("\n".utf8))
            }
            return 0

        case "import":
            let replace = rest.contains("--replace")
            let files = rest.filter { $0 != "--replace" }
            guard files.count == 1 else { throw CLI.Failure("presets import FILE [--replace]") }
            let url = URL(fileURLWithPath: files[0])
            guard let data = Inspector.read(url: url) else { throw CLI.Failure("can't read \(files[0])") }
            try presets.importFile(try PresetsFile.decode(data), replace: replace)

        default:
            throw CLI.Failure("presets takes list, add, delete, default, hide, show, favorite, unfavorite, export or import")
        }
        try PresetsStore.save(presets)
        return 0
    }
}
