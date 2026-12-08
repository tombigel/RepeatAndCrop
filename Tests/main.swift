// Tests (no Xcode needed): run ./Tests/run.sh
// Every conformance fixture's project decodes and validates, and its layout and
// marks match the expected output (spec/SPEC.md §12).

import CoreGraphics
import Compression
import Foundation
import ImageIO
import CryptoKit

var failures = 0
var passed = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passed += 1
    } else {
        failures += 1
        print("✗ \(message)")
    }
}

let tolerance = 0.01
func sha256Hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= tolerance + 1e-9 }

func compareLayout(_ name: String, _ actual: Layout, _ expected: Layout) {
    check(actual.sheets.count == expected.sheets.count, "\(name): \(actual.sheets.count) sheets, expected \(expected.sheets.count)")
    for (s, sheet) in expected.sheets.enumerated() where s < actual.sheets.count {
        let items = actual.sheets[s].items
        check(actual.sheets[s].group == sheet.group, "\(name): sheet \(s) group \(String(describing: actual.sheets[s].group)), expected \(String(describing: sheet.group))")
        check(items.count == sheet.items.count, "\(name): sheet \(s) has \(items.count) items, expected \(sheet.items.count)")
        for (i, e) in sheet.items.enumerated() where i < items.count {
            let a = items[i]
            let ok = a.artwork == e.artwork && a.rotation == e.rotation && (a.autoTurned ?? false) == (e.autoTurned ?? false)
                && near(a.x, e.x) && near(a.y, e.y) && near(a.w, e.w) && near(a.h, e.h) && near(a.bleed, e.bleed) && near(a.bleedV, e.bleedV)
            check(ok, "\(name): sheet \(s) item \(i) is \(a), expected \(e)")
        }
    }
    let key = { (w: Layout.Warning) in "\(w.code.rawValue):\(w.artwork ?? "")" }
    check(actual.warnings.map(key).sorted() == expected.warnings.map(key).sorted(), "\(name): warnings \(actual.warnings), expected \(expected.warnings)")
}

func compareMarks(_ name: String, _ actual: MarksOutput, _ expected: MarksOutput) {
    check(actual.sheets.count == expected.sheets.count, "\(name): marks for \(actual.sheets.count) sheets, expected \(expected.sheets.count)")
    for (s, segments) in expected.sheets.enumerated() where s < actual.sheets.count {
        var remaining = actual.sheets[s]
        check(remaining.count == segments.count, "\(name): sheet \(s) has \(remaining.count) mark segments, expected \(segments.count)")
        for e in segments where e.count == 4 {
            let index = remaining.firstIndex { a in
                a.count == 4 && ((near(a[0], e[0]) && near(a[1], e[1]) && near(a[2], e[2]) && near(a[3], e[3]))
                    || (near(a[0], e[2]) && near(a[1], e[3]) && near(a[2], e[0]) && near(a[3], e[1])))
            }
            check(index != nil, "\(name): sheet \(s) is missing mark segment \(e)")
            if let index { remaining.remove(at: index) }
        }
    }
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let fixtures = root.appendingPathComponent("spec/fixtures")
let names = (try? FileManager.default.contentsOfDirectory(atPath: fixtures.path))?
    .filter { name in
        var isDir: ObjCBool = false
        return !name.hasPrefix(".") && FileManager.default.fileExists(atPath: fixtures.appendingPathComponent(name).path, isDirectory: &isDir) && isDir.boolValue
    }
    .sorted() ?? []

check(!names.isEmpty, "no fixtures found in \(fixtures.path); run: git submodule update --init")

for name in names {
    let dir = fixtures.appendingPathComponent(name)
    do {
        let project = try Project.load(from: dir.appendingPathComponent("project.json"))
        check(!project.artwork.isEmpty, "\(name): project has no artwork")
    } catch {
        check(false, "\(name): project.json: \(error.localizedDescription)")
    }
    do {
        let project = try Project.load(from: dir.appendingPathComponent("project.json"))
        let infos = try JSONDecoder().decode([ArtworkInfo].self, from: Data(contentsOf: dir.appendingPathComponent("artwork.json")))
        let expected = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: dir.appendingPathComponent("expected-layout.json")))
        let actual = LayoutEngine.layout(project, infos: infos)
        compareLayout(name, actual, expected)

        let marksURL = dir.appendingPathComponent("expected-marks.json")
        if FileManager.default.fileExists(atPath: marksURL.path) {
            let expectedMarks = try JSONDecoder().decode(MarksOutput.self, from: Data(contentsOf: marksURL))
            compareMarks(name, MarksEngine.marks(project, layout: actual), expectedMarks)
        }
    } catch {
        check(false, "\(name): \(error)")
    }
}

// Validation rules beyond the JSON structure.
if let first = names.first,
   let data = try? Data(contentsOf: fixtures.appendingPathComponent("\(first)/project.json")),
   var project = try? JSONDecoder().decode(Project.self, from: data) {
    project.apiVersion = "2.0"
    check(project.validationErrors().contains { $0.contains("apiVersion") }, "a newer major apiVersion is refused")
    project.apiVersion = "1.0"
    project.marks.color = "red"
    check(project.validationErrors().contains { $0.contains("color") }, "a bad mark color is refused")
}

// MARK: - Built-in presets match spec/presets/builtin.json

if let data = try? Data(contentsOf: root.appendingPathComponent("spec/presets/builtin.json")),
   let file = try? JSONDecoder().decode(PresetsFile.self, from: data) {
    check(file.sheets == BuiltinPresets.sheets, "built-in sheet presets differ from spec/presets/builtin.json")
    check(file.artwork == BuiltinPresets.artwork, "built-in artwork presets differ from spec/presets/builtin.json")
    check(file.layouts == BuiltinPresets.layouts, "built-in layouts differ from spec/presets/builtin.json")
} else {
    check(false, "spec/presets/builtin.json is missing or unreadable")
}

// MARK: - Layout presets (spec fixtures/layout-presets.json, §11)

do {
    struct Cases: Decodable {
        struct Apply: Decodable { let name: String; let project: Project; let layout: LayoutSettings; let expected: Project }
        struct Default: Decodable { let name: String; let store: PresetsFile; let expected: String; let expectedLayout: LayoutSettings? }
        struct Expected: Decodable { let layouts: [LayoutPreset]?; let defaultLayout: String?; let favorites: PresetsFile.Hidden? }
        struct Merge: Decodable { let name: String; let store: PresetsFile; let file: PresetsFile; let replace: Bool; let expected: Expected }
        let apply: [Apply]
        let defaultLayout: [Default]
        let merge: [Merge]
    }
    let url = root.appendingPathComponent("spec/fixtures/layout-presets.json")
    if let data = try? Data(contentsOf: url) {
        do {
            let cases = try JSONDecoder().decode(Cases.self, from: data)
            for c in cases.apply {
                check(Presets.apply(c.layout, to: c.project) == c.expected, "layout presets apply: \(c.name)")
            }
            for c in cases.defaultLayout {
                let d = Presets(user: c.store).defaultLayout
                check(d.name == c.expected && (c.expectedLayout == nil || d.layout == c.expectedLayout), "layout presets default: \(c.name) (got \(d.name))")
            }
            for c in cases.merge {
                var p = Presets(user: c.store)
                do { try p.importFile(c.file, replace: c.replace) } catch { check(false, "layout presets merge: \(c.name): \(error)"); continue }
                check(p.user.layouts == c.expected.layouts && p.user.defaultLayout == c.expected.defaultLayout
                      && (c.expected.favorites == nil || p.user.favorites == c.expected.favorites),
                      "layout presets merge: \(c.name) (got \(p.user.layouts?.map(\.name) ?? []), \(p.user.defaultLayout ?? "nil"))")
            }
            check(cases.apply.count + cases.defaultLayout.count + cases.merge.count == 10, "layout presets: all 10 cases ran")
            // A presets file from before 1.0: `favourites` is read, and written back as `favorites`.
            if let old = try? PresetsFile.decode(Data(#"{"apiVersion":"1.0","sheets":[],"artwork":[],"favourites":{"sheets":["A3"]}}"#.utf8)) {
                let out = String(decoding: old.encoded(), as: UTF8.self)
                check(old.favorites?.sheets == ["A3"] && out.contains("\"favorites\"") && !out.contains("favourites"), "presets: old favourites key read, favorites written")
            } else { check(false, "presets: a file with favourites decodes") }
        } catch { check(false, "spec/fixtures/layout-presets.json doesn't decode: \(error)") }
    } else { check(false, "spec/fixtures/layout-presets.json is missing") }

    // The file's checks: bad layouts, too many, deep JSON, other apps' preferences kept.
    var bad = PresetsFile()
    var l = LayoutSettings(LayoutCommand.defaultProject(art: []))
    l.grid.perSheet = 0
    bad.layouts = [.init(name: "Bad", layout: l)]
    check((try? PresetsFile.decode(bad.encoded())) == nil, "a layout with perSheet 0 is refused")
    bad.layouts = [.init(name: "Bell\u{7}", layout: LayoutSettings(LayoutCommand.defaultProject(art: [])))]
    check((try? PresetsFile.decode(bad.encoded())) == nil, "a layout name with control characters is refused")
    bad.layouts = Array(repeating: .init(name: "x", layout: LayoutSettings(LayoutCommand.defaultProject(art: []))), count: 201)
    check((try? PresetsFile.decode(bad.encoded())) == nil, "more than 200 layouts are refused")
    let deep = Data(("{\"apiVersion\":\"1.0\",\"sheets\":[],\"artwork\":[],\"app\":{\"web\":" + String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000) + "}}").utf8)
    check((try? PresetsFile.decode(deep)) == nil, "deeply nested app preferences are refused")
    var withApp = Presets(user: PresetsFile())
    withApp.user.app = ["web": .object(["units": .string("in")])]
    withApp.setMacPreferences(["units": .string("mm")])
    let round = try? PresetsFile.decode(withApp.user.encoded())
    check(round?.app?["web"] == .object(["units": .string("in")]) && Presets(user: round ?? PresetsFile()).macPreferences["units"] == .string("mm"),
          "other apps' preferences are kept; ours are read")
    var p = Presets(user: PresetsFile())
    check((try? p.deleteLayout("Standard")) == nil, "the built-in layout can't be deleted")
    try? p.saveLayout(.init(name: "Cards", layout: LayoutSettings(LayoutCommand.defaultProject(art: []))))
    try? p.setDefaultLayout("cards")
    try? p.renameLayout("Cards", to: "Card sheets")
    check(p.defaultLayout.name == "Card sheets", "renaming the default layout keeps it the default")
    try? p.deleteLayout("card SHEETS")
    check(p.user.defaultLayout == nil && p.defaultLayout.name == "Standard", "deleting the default layout falls back to Standard")
}

// MARK: - CLI, run as a separate process

let cliPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("repeatcrop-tests-\(ProcessInfo.processInfo.processIdentifier)")
try? FileManager.default.removeItem(at: scratch)
try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: scratch) }

@discardableResult
func cli(_ args: [String], env: [String: String] = [:]) -> (code: Int32, out: Data, err: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: cliPath)
    p.arguments = args
    var environment = ProcessInfo.processInfo.environment
    environment["REPEATCROP_PRESETS"] = scratch.appendingPathComponent("presets.json").path
    for (k, v) in env { environment[k] = v }
    p.environment = environment
    let out = Pipe(), err = Pipe()
    p.standardOutput = out
    p.standardError = err
    do { try p.run() } catch { return (127, Data(), "\(error)") }
    let o = out.fileHandleForReading.readDataToEndOfFile()
    let e = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, o, String(decoding: e, as: UTF8.self))
}

/// A PNG of the given pixel size.
func writePNG(_ url: URL, _ w: Int, _ h: Int) {
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
          let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

/// PNG bytes of the given pixel size.
func pngData(_ w: Int, _ h: Int) -> Data {
    let url = scratch.appendingPathComponent("tmp-\(w)x\(h).png")
    writePNG(url, w, h)
    return (try? Data(contentsOf: url)) ?? Data()
}

/// An SVG with the natural size, warnings and imageDpi of `info`: a 300 × 300 px PNG drawn
/// at the size that gives the dpi, a text element for `svg_text`, a script for `svg_content_removed`.
func writeSVG(_ url: URL, _ info: ArtworkInfo) {
    var body = ""
    if let dpi = info.imageDpi {
        let side = 96 * 300 / dpi
        body += "<image width=\"\(side)\" height=\"\(side)\" href=\"data:image/png;base64,\(pngData(300, 300).base64EncodedString())\"/>"
    }
    if info.warnings?.contains(.svgText) == true { body += "<text x=\"1\" y=\"10\">Hi</text>" }
    if info.warnings?.contains(.svgContentRemoved) == true { body += "<script>alert(1)</script>" }
    let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(info.pageWidth ?? 10)mm\" height=\"\(info.pageHeight ?? 10)mm\">\(body)</svg>"
    try? Data(svg.utf8).write(to: url)
}

/// A one-page PDF of the given size in mm.
func writePDF(_ url: URL, _ wmm: Double, _ hmm: Double) {
    var box = CGRect(x: 0, y: 0, width: wmm * 72 / 25.4, height: hmm * 72 / 25.4)
    guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
    ctx.beginPDFPage(nil); ctx.endPDFPage(); ctx.closePDF()
}

// SVG natural size cases (spec fixtures/svg-natural-size.json).
struct SVGCase: Decodable { var name: String; var svg: String; var size: [Double]? }
if let data = try? Data(contentsOf: fixtures.appendingPathComponent("svg-natural-size.json")),
   let cases = try? JSONDecoder().decode([SVGCase].self, from: data) {
    check(cases.count > 10, "SVG size cases load")
    for c in cases {
        let info = Inspector.inspect(data: Data(c.svg.utf8), id: "a")
        if let size = c.size {
            check(info?.kind == .vector && near(info?.pageWidth ?? -1, size[0]) && near(info?.pageHeight ?? -1, size[1]),
                  "SVG size: \(c.name): expected \(size), got \(String(describing: info.map { [$0.pageWidth, $0.pageHeight] }))")
        } else {
            check(info == nil, "SVG size: \(c.name): expected load_failed")
        }
    }
} else { check(false, "SVG size cases missing; update the spec submodule") }

// SVG checks (spec fixtures/svg-checks.json, §9 step 8): warnings as a set, imageDpi within 0.01.
struct SVGCheckCase: Decodable { var name: String; var svg: String; var warnings: [String]; var imageDpi: Double? }
if let data = try? Data(contentsOf: fixtures.appendingPathComponent("svg-checks.json")),
   let cases = try? JSONDecoder().decode([SVGCheckCase].self, from: data) {
    check(cases.count > 10, "SVG check cases load")
    for c in cases {
        guard let info = Inspector.inspect(data: Data(c.svg.utf8), id: "a") else {
            check(false, "SVG checks: \(c.name): load_failed"); continue
        }
        let got = Set((info.warnings ?? []).map(\.rawValue))
        check(got == Set(c.warnings), "SVG checks: \(c.name): warnings \(got.sorted()), expected \(c.warnings.sorted())")
        let dpiOK = switch (info.imageDpi, c.imageDpi) {
        case (nil, nil): true
        case let (a?, e?): near(a, e)
        default: false
        }
        check(dpiOK, "SVG checks: \(c.name): imageDpi \(String(describing: info.imageDpi)), expected \(String(describing: c.imageDpi))")
    }
} else { check(false, "SVG check cases missing; update the spec submodule") }

// The 20 MB SVG limit (§9 step 1, §13): a valid SVG just over it gets load_failed.
do {
    let head = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><desc>"#.utf8)
    let tail = Data("</desc></svg>".utf8)
    var big = head
    big.append(Data(repeating: UInt8(ascii: "x"), count: ArtworkLimits.maxSVGBytes - head.count - tail.count))
    big.append(tail)
    check(big.count == 20 * 1024 * 1024 && Inspector.inspect(data: big, id: "a") != nil, "SVG of exactly 20 MB is read")
    big.insert(UInt8(ascii: "x"), at: head.count)
    check(Inspector.inspect(data: big, id: "a") == nil && SVG.parse(big) == nil, "SVG over 20 MB gets load_failed")
}

if FileManager.default.isExecutableFile(atPath: cliPath) {
    for name in names {
        let src = fixtures.appendingPathComponent(name)
        let dir = scratch.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let project = try? Project.load(from: src.appendingPathComponent("project.json")),
              let infos = try? JSONDecoder().decode([ArtworkInfo].self, from: Data(contentsOf: src.appendingPathComponent("artwork.json"))),
              let expected = try? JSONDecoder().decode(Layout.self, from: Data(contentsOf: src.appendingPathComponent("expected-layout.json"))) else {
            check(false, "\(name): can't read the fixture for the CLI test"); continue
        }
        try? FileManager.default.copyItem(at: src.appendingPathComponent("project.json"), to: dir.appendingPathComponent("project.json"))
        for art in project.artwork {
            guard let info = infos.first(where: { $0.id == art.id }), let path = art.source.path else { continue }
            let url = dir.appendingPathComponent(path)
            if info.kind == .raster { writePNG(url, Int(info.pixelWidth ?? 1), Int(info.pixelHeight ?? 1)) }
            else if info.imageDpi != nil || info.warnings != nil { writeSVG(url, info) }
            else { writePDF(url, info.pageWidth ?? 10, info.pageHeight ?? 10) }
        }
        let projectPath = dir.appendingPathComponent("project.json").path
        let r = cli(["--project", projectPath, "--layout-json"])
        if r.code == 0, let layout = try? JSONDecoder().decode(Layout.self, from: r.out) {
            compareLayout("CLI \(name)", layout, expected)
        } else {
            check(false, "CLI \(name): --layout-json exited \(r.code): \(r.err)")
        }
        let marksURL = src.appendingPathComponent("expected-marks.json")
        if let data = try? Data(contentsOf: marksURL), let expectedMarks = try? JSONDecoder().decode(MarksOutput.self, from: data) {
            let m = cli(["--project", projectPath, "--marks-json"])
            if let got = try? JSONDecoder().decode(MarksOutput.self, from: m.out) { compareMarks("CLI \(name)", got, expectedMarks) }
            else { check(false, "CLI \(name): --marks-json exited \(m.code): \(m.err)") }
        }
        if !expected.warnings.isEmpty {
            check(cli(["--project", projectPath, "--layout-json", "--strict"]).code == 1, "CLI \(name): --strict with warnings exits 1")
        }
    }

    // Artwork files, options, units and save-project.
    let card = scratch.appendingPathComponent("card.png")
    writePNG(card, 1004, 650)
    let r1 = cli([card.path, "--size", "3.5x2in", "--no-rotate", "--copies", "2", "--layout-json"])
    if let l = try? JSONDecoder().decode(Layout.self, from: r1.out), let item = l.sheets.first?.items.first {
        check(l.sheets[0].items.count == 2 && abs(item.w - 88.9) < 0.01 && abs(item.h - 50.8) < 0.01, "CLI: --size in inches and --copies N")
    } else { check(false, "CLI: artwork-file run failed: \(r1.err)") }
    let saved = scratch.appendingPathComponent("job.repeatcrop.json")
    let r2 = cli([card.path, "--sheet", "a4", "--landscape", "--mark-color", "#f00", "--save-project", saved.path, "--marks-json"])
    if let p = try? Project.load(from: saved) {
        check(r2.code == 0 && p.artwork.first?.source.path == "card.png" && p.marks.color == "#FF0000"
              && p.sheet.orientation == .landscape && p.sheet.size.preset == "A4", "CLI: --save-project writes the effective project")
    } else { check(false, "CLI: --save-project wrote nothing: \(r2.err)") }
    check(cli([card.path, "--save-project", "/tmp/elsewhere/x.json", "--layout-json"]).code == 2, "CLI: --save-project outside the artwork folder is refused")
    let r3 = cli([card.path, "--per-sheet", "4", "--layout-json"])
    check(r3.code == 0 && ((try? JSONDecoder().decode(Layout.self, from: r3.out))?.sheets.first?.items.count ?? 0) == 4, "CLI: --per-sheet takes the artwork's shape")
    check(cli([card.path, "--size", "85x55", "--per-sheet", "4", "--layout-json"]).code == 2, "CLI: --size with --per-sheet is an error")
    check(cli([card.path]).code == 2, "CLI: no output is an error")
    check(cli([card.path, "--bogus", "--layout-json"]).code == 2, "CLI: an unknown option is an error")
    check(cli([card.path, "--layout-json", "--marks-json"]).code == 2, "CLI: both JSON outputs is an error")

    // A project path that escapes its folder is not read.
    let escaping = scratch.appendingPathComponent("escape")
    try? FileManager.default.createDirectory(at: escaping, withIntermediateDirectories: true)
    if var p = try? Project.load(from: saved) {
        p.artwork[0].source.path = "../card.png"
        try? JSONEncoder().encode(p).write(to: escaping.appendingPathComponent("p.json"))
        let r = cli(["--project", escaping.appendingPathComponent("p.json").path, "--layout-json"])
        check(r.err.contains("load_failed"), "CLI: a path with .. is refused (load_failed)")
    }

    // PDF output (§9).
    let jpeg = scratch.appendingPathComponent("photo.jpg")
    if let ctx = CGContext(data: nil, width: 1004, height: 650, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
       let image = ctx.makeImage(),
       let dest = CGImageDestinationCreateWithURL(jpeg as CFURL, "public.jpeg" as CFString, 1, nil) {
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
    let vector = scratch.appendingPathComponent("vector.pdf")
    writePDF(vector, 85, 55)
    let sheetPDF = scratch.appendingPathComponent("sheet.pdf")
    let r5 = cli([jpeg.path, card.path, vector.path, "--copies", "7", "--marks", "outer,inner", "--mark-outline", "-o", sheetPDF.path])
    if r5.code == 0, let bytes = try? Data(contentsOf: sheetPDF), let doc = CGPDFDocument(sheetPDF as CFURL),
       let layoutData = cli([jpeg.path, card.path, vector.path, "--copies", "7", "--layout-json"]).out as Data?,
       let layout = try? JSONDecoder().decode(Layout.self, from: layoutData) {
        check(doc.numberOfPages == layout.sheets.count && layout.sheets.count > 1, "PDF: one page per sheet")
        let box = doc.page(at: 1)?.getBoxRect(.mediaBox) ?? .zero
        check(abs(box.width - 210 * 72 / 25.4) < 0.01 && abs(box.height - 297 * 72 / 25.4) < 0.01, "PDF: MediaBox is the sheet size")
        if let original = try? Data(contentsOf: jpeg) {
            check(bytes.range(of: original) != nil, "PDF: JPEG bytes embedded unchanged")
        }
        check(bytes.range(of: Data("/JavaScript".utf8)) == nil && bytes.range(of: Data("/Launch".utf8)) == nil
              && bytes.range(of: Data("/EmbeddedFile".utf8)) == nil, "PDF: no JavaScript, launch actions or embedded files")
    } else {
        check(false, "PDF: render failed (\(r5.code)): \(r5.err)")
    }
    // SVG artwork (§9): drawn as vectors, placed like any vector artwork.
    let svgURL = scratch.appendingPathComponent("card.svg")
    let svgText = """
    <svg xmlns="http://www.w3.org/2000/svg" width="170" height="110" viewBox="0 0 170 110" onload="alert(1)">
    <style>.dot { fill: #ff0000 }</style>
    <rect width="170" height="110" fill="#0000ff"/><circle class="dot" cx="85" cy="55" r="30"/>
    <image href="http://127.0.0.1:9/x.png" width="10" height="10"/><script>alert(1)</script>
    <foreignObject width="10" height="10"><div xmlns="http://www.w3.org/1999/xhtml">x</div></foreignObject>
    </svg>
    """
    try? Data(svgText.utf8).write(to: svgURL)
    if let prepared = SVG.parse(Data(svgText.utf8))?.prepared {
        let text = String(decoding: prepared, as: UTF8.self)
        check(!text.contains("script") && !text.contains("foreignObject") && !text.contains("onload") && !text.contains("http://127"),
              "SVG: scripts, foreignObject, handlers and external references are removed")
    } else { check(false, "SVG: card parses") }
    let svgPDF = scratch.appendingPathComponent("svg.pdf")
    let svgArgs = [svgURL.path, "--size", "85x55", "--copies", "1"]
    let r7 = cli(svgArgs + ["-o", svgPDF.path])
    if r7.code == 0, let bytes = try? Data(contentsOf: svgPDF), let page = CGPDFDocument(svgPDF as CFURL)?.page(at: 1),
       let l = try? JSONDecoder().decode(Layout.self, from: cli(svgArgs + ["--layout-json"]).out), let item = l.sheets.first?.items.first {
        check(bytes.range(of: Data("/Image".utf8)) == nil, "SVG: drawn as vectors (no image in the PDF)")
        // Rasterize at 2 px per mm and sample: the center is the red dot, near a corner is blue.
        let s = 2.0, W = Int(210 * s), H = Int(297 * s)
        if let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
            ctx.scaleBy(x: s * 25.4 / 72, y: s * 25.4 / 72)
            ctx.drawPDFPage(page)
            let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
            func rgb(_ xmm: Double, _ ymm: Double) -> (Int, Int, Int) {
                let o = (Int(ymm * s) * W + Int(xmm * s)) * 4 // bitmap rows run top-down
                return (Int(px[o]), Int(px[o + 1]), Int(px[o + 2]))
            }
            let c = rgb(item.x + item.w / 2, item.y + item.h / 2), corner = rgb(item.x + 3, item.y + 3), out = rgb(item.x - 3, item.y - 3)
            check(c.0 > 200 && c.2 < 60 && corner.2 > 200 && corner.0 < 60 && out == (255, 255, 255),
                  "SVG: placed at the item with its content in place (center \(c), corner \(corner), outside \(out))")
        }
    } else { check(false, "SVG: render failed (\(r7.code)): \(r7.err)") }
    // Background color (§9): fills the printable area under the artwork, not the margin.
    let bgPDF = scratch.appendingPathComponent("bg.pdf")
    let rbg = cli(svgArgs + ["--background", "#0f0", "--copies", "2", "-o", bgPDF.path])
    if rbg.code == 0, let page = CGPDFDocument(bgPDF as CFURL)?.page(at: 1) {
        let s = 1.0, W = 210, H = 297
        if let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
            ctx.scaleBy(x: s * 25.4 / 72, y: s * 25.4 / 72)
            ctx.drawPDFPage(page)
            let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
            func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) { let o = (y * W + x) * 4; return (Int(px[o]), Int(px[o + 1]), Int(px[o + 2])) }
            let inside = rgb(12, 12), margin = rgb(4, 4)
            check(inside.1 > 200 && inside.0 < 60 && margin == (255, 255, 255), "background fills the printable area only (inside \(inside), margin \(margin))")
        }
    } else { check(false, "background render failed: \(rbg.err)") }
    check(cli(svgArgs + ["--background", "green", "--layout-json"]).code == 2, "--background rejects a non-color")
    // Automatic mark color (§9): white over a dark background, black over a light one.
    func autoMarkGrays(_ background: String) -> [Int]? {
        let pdf = scratch.appendingPathComponent("auto-\(background.dropFirst()).pdf")
        let args = svgArgs + ["--background", background, "--marks", "inner,outer", "--mark-weight", "2", "--copies", "4"]
        guard cli(args + ["--mark-color", "auto", "-o", pdf.path]).code == 0, let page = CGPDFDocument(pdf as CFURL)?.page(at: 1),
              let segs = (try? JSONDecoder().decode(MarksOutput.self, from: cli(args + ["--marks-json"]).out))?.sheets.first, !segs.isEmpty else { return nil }
        let s = 4.0, W = 840, H = 1188
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.scaleBy(x: s * 25.4 / 72, y: s * 25.4 / 72)
        ctx.drawPDFPage(page)
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        return segs.map { seg in
            let mx = (seg[0] + seg[2]) / 2, my = (seg[1] + seg[3]) / 2
            return Int(px[(Int(my * s) * W + Int(mx * s)) * 4 + 1])
        }
    }
    if let dark = autoMarkGrays("#101010"), let light = autoMarkGrays("#F0F0F0") {
        check(dark.allSatisfy { $0 > 200 } && light.allSatisfy { $0 < 60 }, "auto marks: white on dark \(dark.prefix(4)), black on light \(light.prefix(4))")
    } else { check(false, "auto marks render failed") }
    // Crosses on dark cards with bleed and a white gap: every arm of every cross white
    // (the user's case: arms reaching into the gap must not turn black on their own).
    do {
        let dark = scratch.appendingPathComponent("dark-card.png")
        let ctx = CGContext(data: nil, width: 850, height: 550, bitsPerComponent: 8, bytesPerRow: 3400,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.21, green: 0.35, blue: 0.43, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 850, height: 550))
        if let dest = CGImageDestinationCreateWithURL(dark as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
        }
        let args = [dark.path, "--size", "85x55", "--bleed", "3", "--gap", "6", "--marks", "inner", "--cross-size", "6",
                    "--mark-weight", "2", "--copies", "6", "--no-rotate"]
        let pdf = scratch.appendingPathComponent("crosses-auto.pdf")
        if cli(args + ["--mark-color", "auto", "-o", pdf.path]).code == 0, let page = CGPDFDocument(pdf as CFURL)?.page(at: 1),
           let segs = (try? JSONDecoder().decode(MarksOutput.self, from: cli(args + ["--marks-json"]).out))?.sheets.first, !segs.isEmpty {
            let s = 8.0, W = 1680, H = 2376
            let bmp = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            bmp.setFillColor(CGColor(gray: 1, alpha: 1)); bmp.fill(CGRect(x: 0, y: 0, width: W, height: H))
            bmp.scaleBy(x: s * 25.4 / 72, y: s * 25.4 / 72)
            bmp.drawPDFPage(page)
            let px = bmp.data!.assumingMemoryBound(to: UInt8.self)
            // Sample each arm a quarter of the way from its start (inside the bleed, on the line).
            let greys = segs.map { seg -> Int in
                let x = seg[0] + (seg[2] - seg[0]) * 0.25, y = seg[1] + (seg[3] - seg[1]) * 0.25
                return Int(px[(Int(y * s) * W + Int(x * s)) * 4 + 1])
            }
            check(greys.allSatisfy { $0 > 200 }, "auto marks: every arm of crosses on dark cards is white: \(greys)")
        } else { check(false, "crosses auto render failed") }
    }
    // --save-project to .repeatcrop writes a package that --project reads back.
    let pkg = scratch.appendingPathComponent("job.repeatcrop")
    let rPkg = cli(svgArgs + ["--save-project", pkg.path, "--layout-json"])
    let lPkg = cli(["--project", pkg.path, "--layout-json"])
    check(rPkg.code == 0 && ProjectPackage.isPackage((try? Data(contentsOf: pkg)) ?? Data()) && lPkg.code == 0 && lPkg.out == rPkg.out,
          "--save-project .repeatcrop writes a package that opens with the same layout")

    let r8 = cli([svgURL.path, "--per-sheet", "1", "--layout-json"])
    if let l = try? JSONDecoder().decode(Layout.self, from: r8.out), let item = l.sheets.first?.items.first {
        let ratio = item.rotation == 90 ? item.h / item.w : item.w / item.h
        check(abs(ratio - 170.0 / 110.0) < 0.001, "SVG: --per-sheet takes the SVG's natural shape")
    } else { check(false, "SVG: --per-sheet failed: \(r8.err)") }

    let missing = scratch.appendingPathComponent("missing.pdf")
    let r6 = cli([scratch.appendingPathComponent("nope.png").path, "-o", missing.path])
    check(r6.code == 0 && r6.err.contains("load_failed") && FileManager.default.fileExists(atPath: missing.path), "PDF: unreadable artwork warns and still writes")
    check(cli([scratch.appendingPathComponent("nope.png").path, "--strict", "-o", scratch.appendingPathComponent("strict.pdf").path]).code == 1
          && !FileManager.default.fileExists(atPath: scratch.appendingPathComponent("strict.pdf").path), "PDF: --strict with warnings writes nothing")

    // Presets.
    check(cli(["presets", "add", "sheet", "My stock", "230x330"]).code == 0, "presets add sheet")
    check(cli(["presets", "add", "artwork", "Sticker", "60x60", "--bleed", "2", "--bleed-around"]).code == 0, "presets add artwork")
    check(cli(["presets", "hide", "sheet", "A5"]).code == 0, "presets hide")
    let list = String(decoding: cli(["presets", "list", "sheets"]).out, as: UTF8.self)
    check(list.contains("My stock\t230x330") && !list.contains("A5\t") && list.contains("A4\t210x297"), "presets list: user added, hidden left out")
    let artList = String(decoding: cli(["presets", "list", "artwork"]).out, as: UTF8.self)
    check(artList.contains("Sticker\t60x60\tbleed 2\taround"), "presets list artwork shows bleed")
    let r4 = cli([card.path, "--sheet", "my STOCK", "--size", "sticker", "--layout-json"])
    if let l = try? JSONDecoder().decode(Layout.self, from: r4.out), let item = l.sheets.first?.items.first {
        check(abs(item.w - 60) < 0.01 && abs(item.bleed - 2) < 0.01, "presets resolve case-insensitively, with the preset's bleed")
    } else { check(false, "CLI with presets failed: \(r4.err)") }
    check(cli(["presets", "delete", "sheet", "A4"]).code == 2, "deleting a built-in is an error")
    check(cli(["presets", "favorite", "sheet", "a3"]).code == 0 && cli(["presets", "favorite", "sheet", "My stock"]).code == 0, "presets favorite")
    let favList = String(decoding: cli(["presets", "list", "sheets"]).out, as: UTF8.self).split(separator: "\n")
    check(favList.first == "a3\t297x420\tfavorite" || favList.first == "A3\t297x420\tfavorite", "favorites listed first: \(favList.prefix(3))")
    check(favList.dropFirst().first?.hasPrefix("My stock\t230x330") == true && favList.dropFirst().first?.hasSuffix("favorite") == true, "favorites keep their order")
    check(cli(["presets", "favorite", "sheet", "No such"]).code == 2, "favorite of an unknown preset is an error")
    check(cli(["presets", "unfavorite", "sheet", "A3"]).code == 0 && !String(decoding: cli(["presets", "list", "sheets"]).out, as: UTF8.self).contains("A3\t297x420\tfavorite"), "presets unfavorite")
    let exported = scratch.appendingPathComponent("presets-export.json")
    check(cli(["presets", "export", exported.path]).code == 0, "presets export")
    check(cli(["presets", "delete", "sheet", "My stock"]).code == 0, "presets delete")
    check(cli(["presets", "show", "sheet", "A5"]).code == 0, "presets show")
    check(cli(["presets", "import", exported.path]).code == 0, "presets import")
    let after = String(decoding: cli(["presets", "list", "sheets"]).out, as: UTF8.self)
    check(after.contains("My stock") && !after.contains("A5\t"), "presets import merges presets and hidden names")

    // Layout presets (§10, §11).
    check(String(decoding: cli(["presets", "list", "layouts"]).out, as: UTF8.self) == "Standard\tdefault\n", "presets list layouts: Standard is the default")
    check(cli(["presets", "add", "layout", "Cards", "--sheet", "A3", "--landscape", "--size", "85x55", "--bleed", "3", "--marks", "outer,inner", "--copies", "fill"]).code == 0, "presets add layout from options")
    check(cli(["presets", "add", "layout", "Bad", "--fit", "contain"]).code == 2, "presets add layout refuses non-layout options")
    check(cli(["presets", "add", "layout", "Bad", card.path]).code == 2, "presets add layout refuses artwork")
    check(cli(["presets", "default", "layout", "cards"]).code == 0, "presets default layout")
    check(String(decoding: cli(["presets", "list", "layouts"]).out, as: UTF8.self) == "Standard\nCards\tdefault\n", "presets list layouts shows the new default")
    let rl = cli([card.path, "--layout", "cards", "--margin", "7", "--save-project", scratch.appendingPathComponent("from-layout.json").path, "--layout-json"])
    if rl.code == 0, let saved = try? Project.decode(Data(contentsOf: scratch.appendingPathComponent("from-layout.json"))) {
        check(saved.sheet.size.preset == "A3" && saved.sheet.orientation == .landscape && saved.grid.bleed == 3 && saved.marks.inner.enabled
              && saved.copies.mode == .fill && saved.sheet.margin == 7, "--layout applies the layout, then options")
    } else { check(false, "--layout failed: \(rl.err)") }
    let plain = cli([card.path, "--save-project", scratch.appendingPathComponent("plain.json").path, "--layout-json"])
    if plain.code == 0, let saved = try? Project.decode(Data(contentsOf: scratch.appendingPathComponent("plain.json"))) {
        check(saved.sheet.size.preset == "A4" && saved.grid.bleed == 0, "without --layout the CLI ignores the default layout")
    } else { check(false, "plain run failed: \(plain.err)") }
    check(cli([card.path, "--layout", "nope", "--layout-json"]).code == 2, "--layout with an unknown name is an error")
    check(cli(["presets", "delete", "layout", "Standard"]).code == 2 && cli(["presets", "delete", "layout", "cards"]).code == 0, "presets delete layout")
} else {
    check(false, "CLI binary not found at '\(cliPath)'; run ./Tests/run.sh")
}


// App: display units and the "Size and count" field.
do {
    let mm = Units(unit: .mm, dpi: 300), inch = Units(unit: .inch, dpi: 300), px = Units(unit: .px, dpi: 300)
    check(mm.format(85) == "85 mm" && mm.format(3.25) == "3.25 mm" && inch.format(25.4) == "1 in" && px.format(25.4) == "300 px", "units format")
    check(mm.parse("3") == 3 && mm.parse("1 cm") == 10 && mm.parse("1in") == 25.4 && near(mm.parse("72 pt") ?? 0, 25.4)
          && inch.parse("2") == 50.8 && near(px.parse("300") ?? 0, 25.4) && mm.parse("abc") == nil && mm.parse("3 furlongs") == nil, "units parse")
    let presets = BuiltinPresets.artwork
    func meaning(_ t: String, _ u: Units = mm) -> SizePhrase.Meaning? { SizePhrase.parse(t, units: u, presets: presets) }
    check(meaning("85x55") == .size(w: 85, h: 55, preset: nil, bleed: nil, bleedModel: nil), "size phrase: 85x55")
    check(meaning("85 × 55 mm") == .size(w: 85, h: 55, preset: nil, bleed: nil, bleedModel: nil), "size phrase: 85 × 55 mm")
    if case let .size(w, h, nil, nil, nil)? = meaning("3.5 x 2 in") { check(near(w, 88.9) && near(h, 50.8), "size phrase: inches") } else { check(false, "size phrase: inches") }
    check(meaning("2x1", inch) == .size(w: 50.8, h: 25.4, preset: nil, bleed: nil, bleedModel: nil), "size phrase: display unit")
    check(meaning("8 per sheet") == .perSheet(8) && meaning("8 up") == .perSheet(8), "size phrase: per sheet")
    check(meaning("40 copies") == .copies(40) && meaning("1 copy") == .copies(1), "size phrase: copies")
    check(meaning("fill") == .fill && meaning("Fill the sheet") == .fill, "size phrase: fill")
    if case .size(85, 55, "Business card"?, _, _)? = meaning("business card") { check(true, "size phrase: preset") } else { check(false, "size phrase: preset") }
    check(meaning("40") == nil && meaning("0 per sheet") == nil && meaning("6000x10") == nil && meaning("hello") == nil, "size phrase: rejects")
    let sug = SizePhrase.suggestions("40 c", units: mm, presets: presets).map(\.title)
    check(sug == ["40 copies"], "size phrase suggestions for '40 c': \(sug)")
    check(SizePhrase.suggestions("40", units: mm, presets: presets).map(\.title) == ["40 copies", "40 per sheet"], "size phrase suggestions for '40'")
    check(SizePhrase.suggestions("", units: mm, presets: presets).count == 4, "size phrase suggestions when empty")
    var p = LayoutCommand.defaultProject(art: ["a.png"])
    SizePhrase.apply(.perSheet(6), to: &p)
    check(p.grid.sizing == .fitN && p.grid.perSheet == 6 && SizePhrase.describe(p, units: mm) == "6 per sheet", "size phrase apply: per sheet")
    SizePhrase.apply(.size(w: 90, h: 50, preset: nil, bleed: nil, bleedModel: nil), to: &p)
    SizePhrase.apply(.copies(12), to: &p)
    check(p.grid.sizing == .fixed && SizePhrase.describe(p, units: mm) == "90 × 50 mm · 12 copies", "size phrase apply: size and copies")
    var q = LayoutCommand.defaultProject(art: ["a.png"])
    let req = JobRequest(sheetName: "a3", landscape: true, itemPreset: "business card", copies: 50, bleed: 3, gap: 2, cropMarks: "guillotine marks")
    let changes = req.apply(to: &q, sheets: BuiltinPresets.sheets, artwork: BuiltinPresets.artwork, units: mm)
    check(q.sheet.size.preset == "A3" && q.sheet.orientation == .landscape && q.grid.preset == "Business card" && q.copies == .init(mode: .exact, n: 50)
          && q.grid.bleed == 3 && q.spacing.gapX == 2 && MarksPreset.of(q.marks) == .guillotine && changes.count == 7, "smart field request applies: \(changes)")
    var r = LayoutCommand.defaultProject(art: ["a.png"])
    let bad = JobRequest(sheetWidth: -5, sheetHeight: 10, itemWidth: 9000, itemHeight: 10, copies: 0, bleed: 500)
    check(bad.apply(to: &r, sheets: [], artwork: [], units: mm).isEmpty && r == LayoutCommand.defaultProject(art: ["a.png"]), "smart field ignores out-of-range values")
    let noisy = JobRequest(sheetName: "A4", landscape: false, itemPreset: "Business card", copies: 1, bleed: 3, gap: 5, margin: 15, cropMarks: "every card")
    check(noisy.grounded(in: "50 business cards with 3 mm bleed on A4") == JobRequest(sheetName: "A4", itemPreset: "Business card", bleed: 3),
          "smart field keeps only what the text mentions")
    check(JobRequest(itemWidth: 52, itemHeight: 70).grounded(in: "50 cards on A4") == JobRequest(), "smart field: no invented item size")
    check(JobRequest(itemWidth: 90, itemHeight: 50).grounded(in: "90 x 50 mm cards") == JobRequest(itemWidth: 90, itemHeight: 50), "smart field: stated item size kept")
    check(JobRequest(perSheet: 12, copies: 1).grounded(in: "12 per sheet") == JobRequest(perSheet: 12), "smart field: per sheet, no invented copies")
    // "Keep aspect ratio" is the app's Keep proportions; fit, rotation and where the bleed goes.
    let aspect = JobRequest(bleed: 3, keepProportions: true, fit: .cover, rotate: false)
    check(aspect.grounded(in: "add 3 mm bleed and keep the aspect ratio") == JobRequest(bleed: 3, keepProportions: true),
          "smart field: aspect ratio kept as Keep proportions, no invented fit or rotation")
    check(JobRequest(bleedInside: false, fit: .contain, rotate: false).grounded(in: "bleed around the size, don't crop the art, no rotating")
          == JobRequest(wantsBleed: true, bleedInside: false, fit: .contain, rotate: false), "smart field: bleed around, contain, no rotation")
    check(JobRequest(rotate: true).grounded(in: "90 x 50 cards") == JobRequest(), "smart field: a 90 in a size isn't rotation")
    check(JobRequest(autoTurn: false).grounded(in: "don't turn photos to match the box") == JobRequest(autoTurn: false)
          && JobRequest(autoTurn: false).grounded(in: "A4, 85 x 55") == JobRequest()
          && JobRequest(autoTurn: false).grounded(in: "A4 in landscape orientation") == JobRequest()
          && JobRequest(autoTurn: false).grounded(in: "don't match artwork orientation") == JobRequest(autoTurn: false),
          "smart field: match artwork orientation only when said (a sheet's orientation isn't it)")
    var turnOff = LayoutCommand.defaultProject(art: [])
    let turnChanges = JobRequest(autoTurn: false).apply(to: &turnOff, sheets: [], artwork: [], units: mm)
    check(turnOff.grid.autoTurn == false && turnChanges == ["Don't match artwork orientation"], "smart field applies turn to match the box: \(turnChanges)")
    // Numbers come from the text with its units, whatever the model made of them.
    let inches = JobRequest(itemWidth: 78.2, itemHeight: 58.4, bleed: 3.2).grounded(in: "cards 3.5 x 2 inches with 1/8 inch bleed")
    check(abs((inches.itemWidth ?? 0) - 88.9) < 1e-9 && abs((inches.itemHeight ?? 0) - 50.8) < 1e-9 && abs((inches.bleed ?? 0) - 3.175) < 1e-9,
          "smart field: inches and fractions read from the text (\(inches))")
    check(JobRequest(sheetWidth: 3200, sheetHeight: 4500).grounded(in: "custom sheet 320 x 450 mm")
          == JobRequest(sheetWidth: 320, sheetHeight: 450), "smart field: sheet size from the text")
    check(JobRequest(itemWidth: 225.6, itemHeight: 250).grounded(in: "90x50 cards") == JobRequest(itemWidth: 90, itemHeight: 50),
          "smart field: the one stated size, not the model's numbers")
    check(JobRequest(bleed: 10).grounded(in: "add bleed") == JobRequest(wantsBleed: true), "smart field: bleed without a number")
    check(JobRequest(gap: 5, margin: 10).grounded(in: "make the gap 5 mm and margin 1 cm") == JobRequest(gap: 5, margin: 10), "smart field: gap and margin with units")
    var noBleed = LayoutCommand.defaultProject(art: ["a.png"]); noBleed.grid.bleed = 0
    check(JobRequest(wantsBleed: true).apply(to: &noBleed, sheets: [], artwork: [], units: mm).count == 1 && noBleed.grid.bleed == JobRequest.usualBleed,
          "smart field: the usual bleed when asked without a number")
    var hasBleed = LayoutCommand.defaultProject(art: ["a.png"]); hasBleed.grid.bleed = 5
    check(JobRequest(wantsBleed: true).apply(to: &hasBleed, sheets: [], artwork: [], units: mm).isEmpty && hasBleed.grid.bleed == 5,
          "smart field: an existing bleed stays")
    var s = LayoutCommand.defaultProject(art: ["a.png", "b.png"])
    let shape = JobRequest(bleed: 3, bleedInside: false, keepProportions: true, fit: .contain, rotate: false)
    let shapeChanges = shape.apply(to: &s, sheets: [], artwork: [], units: mm)
    check(s.grid.bleed == 3 && s.grid.bleedModel == .around && s.grid.bleedProportional == true && s.artwork.allSatisfy { $0.fit == .contain }
          && s.grid.rotate == false && shapeChanges.contains("Keep proportions") && shapeChanges.count == 5, "smart field applies bleed, proportions, fit, rotation: \(shapeChanges)")
    var m = p.marks
    MarksPreset.guillotine.apply(to: &m)
    check(MarksPreset.of(m) == .guillotine && m.outer.style == .edge, "marks presets round-trip")
}


// App: edge color for the automatic background.
do {
    func png(_ draw: (CGContext) -> Void) -> Data {
        let ctx = CGContext(data: nil, width: 200, height: 120, bitsPerComponent: 8, bytesPerRow: 800,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx)
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }
    let solid = png { c in
        c.setFillColor(CGColor(srgbRed: 0.12, green: 0.31, blue: 0.37, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
        c.setFillColor(CGColor(srgbRed: 1, green: 0.8, blue: 0.2, alpha: 1)); c.fill(CGRect(x: 60, y: 30, width: 80, height: 60))
    }
    let edge = EdgeColor.of(data: solid)
    check(edge != nil && EdgeColor.same(edge!, "#1F4F5E"), "edge color of a card with a solid border: \(edge ?? "nil")")
    let mixed = png { c in
        c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 120))
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 20, height: 120))
    }
    check(EdgeColor.of(data: mixed) == nil, "no edge color when the edge has two colors")
    let clear = png { _ in }
    check(EdgeColor.of(data: clear) == nil, "no edge color for transparent edges")
    check(EdgeColor.isWhite("#FDFEFF") && !EdgeColor.isWhite("#1F4E5F"), "near-white is white")
}


// Project packages (§4): every case in spec/packages opens or is refused as listed.
do {
    struct Cases: Decodable { struct Case: Decodable { var file: String; var ok: Bool; var why: String }; var artworkSha256: [String: String]; var cases: [Case] }
    let dir = root.appendingPathComponent("spec/packages")
    if let data = try? Data(contentsOf: dir.appendingPathComponent("cases.json")), let list = try? JSONDecoder().decode(Cases.self, from: data) {
        check(list.cases.count >= 10, "package cases found")
        for c in list.cases {
            let bytes = (try? Data(contentsOf: dir.appendingPathComponent(c.file))) ?? Data()
            let result = try? ProjectPackage.read(bytes)
            if c.ok, let r = result, let art = r.project.artwork.first,
               let entry = ArtworkLoader.data(for: art, projectFolder: nil, explicit: [:], archive: r.entries) {
                let hex = sha256Hex(entry)
                check(hex == list.artworkSha256[art.id], "package \(c.file): artwork bytes match")
            } else {
                check(!c.ok && result == nil, "package \(c.file): \(c.ok ? "should open" : "should be refused") (\(c.why))")
            }
        }
    } else { check(false, "spec/packages/cases.json missing; update the spec submodule") }
    // Write then read: the same project, the bytes under artwork/.
    var p = LayoutCommand.defaultProject(art: [])
    let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
    p.artwork = [.init(id: "a1", name: "card.png", source: .init(path: nil, page: nil, data: bytes.base64EncodedString(), type: "image/png"), fit: .cover, override: nil),
                 .init(id: "a2", name: "card.png", source: .init(path: nil, page: nil, data: bytes.base64EncodedString(), type: "image/png"), fit: .cover, override: nil)]
    let (packed, entries) = ProjectPackage.embed(p, bytes: { Data(base64Encoded: $0.source.data ?? "") }, isLinked: { _ in false })
    let zip = ProjectPackage.write(project: packed, entries: entries)
    if let back = try? ProjectPackage.read(zip) {
        check(back.project.artwork.map { $0.source.path ?? "" } == ["artwork/card.png", "artwork/2-card.png"] && back.project.artwork.allSatisfy { $0.source.data == nil }
              && back.entries["artwork/card.png"] == bytes, "package round trip: unique names, bytes kept, no base64")
    } else { check(false, "package round trip reads back") }
    check((try? ProjectPackage.read(Data("PK\u{3}\u{4}xx".utf8))) == nil, "a broken package is refused")
}

// Other output formats (§9.1): every case in spec/formats/cases.json, then the real
// scaling, rasterizing and the CLI's --format.
do {
    struct Cases: Decodable {
        struct Image: Decodable { var sheet: String; var w: Double; var h: Double; var dpi: Int; var px: [Int] }
        struct Small: Decodable { var why: String; var px: [Double]; var boxes: [[Double]]; var dpi: Int; var scale: Double; var scaled: Bool; var result: [Int] }
        var images: [Image]; var pdfSmall: [Small]
    }
    if let data = try? Data(contentsOf: root.appendingPathComponent("spec/formats/cases.json")),
       let cases = try? JSONDecoder().decode(Cases.self, from: data) {
        for c in cases.images {
            let (w, h) = OutputFormat.imageSize(w: c.w, h: c.h, dpi: c.dpi)
            check([w, h] == c.px, "formats: \(c.sheet) at \(c.dpi) dpi is \(c.px), got \([w, h])")
        }
        for c in cases.pdfSmall {
            let s = OutputFormat.scale(px: (c.px[0], c.px[1]), boxes: c.boxes.map { ($0[0], $0[1]) }, dpi: c.dpi)
            let result = OutputFormat.isScaled(s) ? [Int((c.px[0] * s).rounded()), Int((c.px[1] * s).rounded())] : c.px.map { Int($0) }
            check(abs(s - c.scale) < 0.001 && OutputFormat.isScaled(s) == c.scaled && result == c.result, "formats: pdf-small, \(c.why)")
        }
    } else { check(false, "spec/formats/cases.json is missing or unreadable") }

    check(OutputFormat.numbered(URL(fileURLWithPath: "/tmp/x/Sheets.png"), 2).lastPathComponent == "Sheets-2.png", "numbered export name")
    let big = pngData(3000, 2000)
    let layout = Layout(sheets: [.init(items: [.init(artwork: "a", x: 0, y: 0, w: 85, h: 55, bleed: 0, rotation: 0)])], warnings: [])
    let small = OutputFormat.smaller(["a": big], layout: layout, dpi: 150)["a"] ?? Data()
    let props = CGImageSourceCreateWithData(small as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
    let pw = props?[kCGImagePropertyPixelWidth] as? Int ?? 0, ph = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
    check(pw == 502 && ph == 335 && small.count < big.count, "pdf-small scales a 3000 × 2000 photo to 502 × 335: \(pw) × \(ph)")
    let tiny = pngData(200, 100)
    check(OutputFormat.smaller(["a": tiny], layout: layout, dpi: 300)["a"] == tiny, "pdf-small leaves low-resolution images alone")

    // CLI: two A6 sheets as PNG at 100 dpi → job-1.png and job-2.png, 413 × 583 px each.
    let out = scratch.appendingPathComponent("job.png")
    let art = scratch.appendingPathComponent("fmt.png")
    writePNG(art, 600, 400)
    let r = cli([art.path, "--sheet", "A6", "--size", "60x40", "--copies", "6", "--format", "png", "--dpi", "100", "-o", out.path])
    let files = [1, 2].map { OutputFormat.numbered(out, $0) }
    let sizes = files.map { url -> [Int] in
        let p = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        return [p?[kCGImagePropertyPixelWidth] as? Int ?? 0, p?[kCGImagePropertyPixelHeight] as? Int ?? 0]
    }
    check(r.code == 0 && sizes == [[413, 583], [413, 583]], "--format png writes one numbered image per sheet: \(sizes) \(r.err)")
    let rs = cli([art.path, "--format", "pdf-small", "--dpi", "150", "-o", scratch.appendingPathComponent("small.pdf").path])
    check(rs.code == 0, "--format pdf-small writes a PDF: \(rs.err)")
    check(cli([art.path, "--format", "gif", "-o", out.path]).code == 2 && cli([art.path, "--dpi", "20", "-o", out.path]).code == 2,
          "--format and --dpi refuse bad values")
}

// Proportional bleed (§6): the clamp, and the CLI flag.
do {
    let a = SizeSettings.proportionalBleed(3, w: 10, h: 20)
    check(near(a.bx, 2) && near(a.by, 4), "proportional bleed 10 × 20, 3 mm → 2 and 4")
    let c = SizeSettings.proportionalBleed(4, w: 25, h: 100)
    check(near(c.bx, 2) && near(c.by, 6), "proportional bleed 1 : 4 is clamped to half and one and a half: \(c)")
    let art = scratch.appendingPathComponent("prop.png")
    writePNG(art, 400, 800)
    let r = cli([art.path, "--size", "40x80", "--bleed", "3", "--bleed-proportional", "--no-rotate", "--copies", "1", "--layout-json"])
    if let l = try? JSONDecoder().decode(Layout.self, from: r.out), let item = l.sheets.first?.items.first {
        check(near(item.w, 36) && near(item.h, 72) && near(item.bleed, 2) && item.bleedY.map { near($0, 4) } == true,
              "--bleed-proportional: 40 × 80 with 3 mm inside cuts to 36 × 72")
    } else { check(false, "--bleed-proportional failed: \(r.err)") }
}

// Item shape from the artwork (the first artwork added sets it).
do {
    let photo = ArtworkInfo(id: "p", kind: .raster, pixelWidth: 4000, pixelHeight: 2828)
    let a = ArtworkShape.size(for: photo, keepingLongSide: 85, printable: (190, 277))
    check(a.map { near($0.w, 85) && near($0.h, 60.1) } == true, "photo shape keeps the long side: \(String(describing: a))")
    let tall = ArtworkInfo(id: "t", kind: .raster, pixelWidth: 1000, pixelHeight: 2000)
    let b = ArtworkShape.size(for: tall, keepingLongSide: 85, printable: (190, 277))
    check(b.map { near($0.w, 42.5) && near($0.h, 85) } == true, "portrait photo shape: \(String(describing: b))")
    let poster = ArtworkInfo(id: "v", kind: .vector, pageWidth: 300, pageHeight: 200)
    let c = ArtworkShape.size(for: poster, keepingLongSide: 85, printable: (190, 277))
    check(c.map { near($0.w, 277) && near($0.h, 184.7) } == true, "vector keeps its real size, shrunk to fit: \(String(describing: c))")
    let card = ArtworkInfo(id: "c", kind: .vector, pageWidth: 90, pageHeight: 50)
    check(ArtworkShape.size(for: card, keepingLongSide: 85, printable: (190, 277)).map { near($0.w, 90) && near($0.h, 50) } == true,
          "vector that fits keeps its size")
}

// Page groups in the app: adding a size, per-artwork groups, editing the shown group.
do {
    var p = LayoutCommand.defaultProject(art: [])
    p.artwork = [.init(id: "a1", name: "Card", source: .init(path: "a1.pdf"), fit: .cover, override: nil),
                 .init(id: "a2", name: "Photo", source: .init(path: "a2.png"), fit: .cover, override: nil)]
    let g = p.addSizeGroup()
    check(g == 1 && p.groups.count == 2 && p.pagesChoice == .sizes && p.groups[1].grid == p.grid, "Another size adds a copy of the current settings")
    var e = p.editing(group: 1)
    e.grid.w = 50; e.grid.h = 50; e.sheet.margin = 7
    p.apply(e, group: 1)
    check(p.groups[1].grid.w == 50 && p.groups[0].grid.w == 85 && p.grid.w == 85 && p.sheet.margin == 7,
          "editing the shown group changes only that group's size; shared settings still apply")
    p.removeGroup(1)
    check(p.pagesChoice == .one && p.pageGroups == nil, "removing down to one group goes back to one layout")
    let infos = ["a1": ArtworkInfo(id: "a1", kind: .vector, pageWidth: 90, pageHeight: 50),
                 "a2": ArtworkInfo(id: "a2", kind: .raster, pixelWidth: 600, pixelHeight: 800)]
    p.usePagesPerArtwork(infos: infos)
    check(p.groups.map { $0.artwork ?? [] } == [["a1"], ["a2"]] && near(p.groups[0].grid.w, 90) && near(p.groups[1].grid.h, 85),
          "each artwork gets its own group sized to its shape")
    p.artwork.removeFirst()
    p.syncPerArtworkGroups(infos: infos)
    check(p.groups.map { $0.artwork ?? [] } == [["a2"]], "per-artwork groups follow the artwork list")
}

// The preview draws sheets straight to bitmaps (no PDF); it must match the PDF render.
do {
    let card = scratch.appendingPathComponent("cmp-card.png")
    writePNG(card, 850, 550)
    var p = LayoutCommand.defaultProject(art: [])
    p.artwork = [.init(id: "a1", name: "c", source: .init(path: nil, page: nil, data: (try? Data(contentsOf: card))?.base64EncodedString(), type: "image/png"), fit: .cover, override: nil)]
    p.sheet.background = "#203040"
    let info = Inspector.inspect(data: try! Data(contentsOf: card), id: "a1")!
    let layout = LayoutEngine.layout(p, infos: [info])
    let marks = MarksEngine.marks(p, layout: layout)
    let sources = ["a1": try! Data(contentsOf: card)]
    let bmp = PDFRenderer.renderBitmaps(p, layout: layout, marks: marks, sources: sources, pixelsPerMM: 2)
    let pdf = PDFRenderer.render(p, layout: layout, marks: marks, sources: sources, drawMarks: false).pdf
    let page = CGDataProvider(data: pdf as CFData).flatMap(CGPDFDocument.init)?.page(at: 1)
    let ref = page.flatMap { OutputFormat.raster($0, dpi: Int(2 * 25.4)) }
    func grey(_ img: CGImage?, _ x: Int, _ y: Int) -> Int {
        guard let img, let data = img.dataProvider?.data, let b = CFDataGetBytePtr(data) else { return -1 }
        return Int(b[y * img.bytesPerRow + x * (img.bitsPerPixel / 8) + 1])
    }
    let points = [(30, 40), (100, 200), (200, 300), (5, 5), (300, 500)]
    let diffs = points.map { abs(grey(bmp.sheets[0], $0.0, $0.1) - grey(ref, $0.0, $0.1)) }
    check(bmp.sheets.count == layout.sheets.count && diffs.allSatisfy { $0 <= 8 }, "preview bitmap matches the PDF render: \(diffs)")
    // Progress reaches 1 and canceling stops the render.
    var last = 0.0
    _ = PDFRenderer.render(p, layout: layout, marks: marks, sources: sources, progress: { last = $0 })
    check(last == 1, "render reports progress to 1")
    let stopped = PDFRenderer.render(p, layout: layout, marks: marks, sources: sources, isCancelled: { true })
    check(stopped.pdf.isEmpty, "a canceled render returns no PDF")
}

// Security limits (§13), from the security review.
do {
    var p = LayoutCommand.defaultProject(art: [])
    p.grid.sizing = .fitN; p.grid.perSheet = 4_000_000_000
    check(!p.validationErrors().isEmpty, "perSheet over 5,000 is refused")
    var q = LayoutCommand.defaultProject(art: []); q.copies = .init(mode: .exact, n: 4_000_000_000)
    check(!q.validationErrors().isEmpty, "copies over 5,000 are refused")
    var r = LayoutCommand.defaultProject(art: []); r.manual = .init(sheets: 30_000_000, items: [])
    check(!r.validationErrors().isEmpty, "manual sheets over 5,000 are refused")
    // Even unvalidated, layout stays bounded and quick.
    q.artwork = [.init(id: "a1", name: "a", source: .init(path: "a.png"), fit: .cover, override: nil)]
    let start = Date()
    let l = LayoutEngine.layout(q, infos: [ArtworkInfo(id: "a1", kind: .raster, pixelWidth: 100, pixelHeight: 100)])
    check(Date().timeIntervalSince(start) < 5 && l.sheets.flatMap(\.items).count <= 5000, "huge copies stop at the 5,000-item limit quickly")
    // A PNG header claiming 25,000 × 20,000 px (500 MP) is refused before decoding.
    func pngHeader(_ w: UInt32, _ h: UInt32) -> Data {
        var d = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = Data("IHDR".utf8)
        for v in [w, h] { ihdr += withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        ihdr += Data([8, 2, 0, 0, 0])
        d += withUnsafeBytes(of: UInt32(13).bigEndian) { Data($0) } + ihdr + withUnsafeBytes(of: CRC32.of(ihdr).bigEndian) { Data($0) }
        return d
    }
    check(Inspector.inspect(data: pngHeader(25_000, 20_000), id: "b") == nil, "a 500 MP image is refused")
    // CSS references to anything but the document or data: are neutralised.
    let css = SVG.cleanCSS("fill: url(http://x/a.svg#p); @import url('http://x/s.css'); stroke: url(#ok); background: url(data:image/png;base64,AA)")
    check(!css.contains("http") && css.contains("url(#ok)") && !css.contains("data:"), "CSS url() other than #id and @import cleaned: \(css)")
}

// A huge comment doesn't stall the SVG parser (Foundation's is very slow on one > 10 MB).
do {
    let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10mm\" height=\"10mm\"><!--" + String(repeating: "x", count: 7_000_000) + "--><rect width=\"5\" height=\"5\"/></svg>"
    let start = Date()
    let doc = SVG.parse(Data(svg.utf8))
    check(doc != nil && Date().timeIntervalSince(start) < 3, "a 7 MB comment parses quickly: \(Date().timeIntervalSince(start)) s")
}

// Security round 2b (§9 step 8, §13).
do {
    let head = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10mm\" height=\"10mm\">"
    let longTag = head + "<path d=\"" + String(repeating: "M0 0", count: 2_000_001) + "\"/></svg>"
    let t0 = Date()
    check(SVG.parse(Data(longTag.utf8)) == nil && Date().timeIntervalSince(t0) < 3, "a tag over 8 MB is refused quickly")
    let wide = head + String(repeating: "<a/>", count: 100_001) + "</svg>"
    let t1 = Date()
    check(SVG.parse(Data(wide.utf8)) == nil && Date().timeIntervalSince(t1) < 3, "over 100,000 elements is refused before parsing")
    check(SVG.parse(Data((head + "<g>").utf8)) == nil, "a document ending inside an element is refused")
    var p = LayoutCommand.defaultProject(art: [])
    p.sheet.margin = 1e300
    check(!p.validationErrors().isEmpty, "lengths over 5,000 mm are refused")
    var q = LayoutCommand.defaultProject(art: [])
    q.artwork = [.init(id: "a1", name: "bad\u{0}name/../x", source: .init(path: nil, page: nil, data: pngData(4, 4).base64EncodedString(), type: "image/png"), fit: .cover, override: nil)]
    check(!q.validationErrors().isEmpty, "names with control characters are refused")
    let (_, entries) = ProjectPackage.embed(q, bytes: { _ in pngData(4, 4) }, isLinked: { _ in false })
    let zip = ProjectPackage.write(project: q, entries: entries)
    let name = entries.first?.name ?? ""
    check((try? ProjectPackage.entries(of: zip)) != nil && name.split(separator: "/").count == 2
          && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }, "package entry names are safe: \(name)")
    // A header claiming 60,000 × 60,000 px makes no thumbnail and no preview copy.
    func pngHeader(_ w: UInt32, _ h: UInt32) -> Data {
        var d = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = Data("IHDR".utf8)
        for v in [w, h] { ihdr += withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        ihdr += Data([8, 2, 0, 0, 0])
        d += withUnsafeBytes(of: UInt32(13).bigEndian) { Data($0) } + ihdr + withUnsafeBytes(of: CRC32.of(ihdr).bigEndian) { Data($0) }
        return d
    }
    check(EdgeColor.thumbnail(data: pngHeader(60_000, 60_000), page: 1) == nil, "no thumbnail for an image over the pixel limit")
    check(ArtworkCheck.rasterProxy(pngHeader(60_000, 60_000)) == nil, "no preview copy for an image over the pixel limit")
}

// Embedded-image limit can't be dodged with another namespace or a second href.
do {
    // A real 25,000 × 20,000 px (500 MP) 1-bit PNG of zeros: tiny once compressed.
    let (W, H) = (25_000, 20_000)
    let rowBytes = 1 + (W + 7) / 8
    var raw = [UInt8](repeating: 0, count: rowBytes * H)
    var deflated = [UInt8](repeating: 0, count: raw.count / 100 + 1024)
    let n = compression_encode_buffer(&deflated, deflated.count, &raw, raw.count, nil, COMPRESSION_ZLIB)
    var a1: UInt32 = 1, a2: UInt32 = 0
    for _ in 0..<raw.count { a2 = (a2 + a1) % 65521 } // bytes are all zero: a1 stays 1
    let zlib = Data([0x78, 0x9C]) + Data(deflated[0..<n]) + withUnsafeBytes(of: ((a2 << 16) | a1).bigEndian) { Data($0) }
    func chunk(_ type: String, _ body: Data) -> Data {
        let t = Data(type.utf8) + body
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + t + withUnsafeBytes(of: CRC32.of(t).bigEndian) { Data($0) }
    }
    var ihdr = Data()
    for v in [UInt32(W), UInt32(H)] { ihdr += withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    ihdr += Data([1, 0, 0, 0, 0])
    let d = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", ihdr) + chunk("IDAT", zlib) + chunk("IEND", Data())
    check(Inspector.pixelSize(of: d).map { $0.0 * $0.1 } == 500_000_000, "the test PNG reads as 500 MP")
    let uri = "data:image/png;base64," + d.base64EncodedString()
    let head = "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"10mm\" height=\"10mm\">"
    let noNS = head + "<image xmlns=\"\" width=\"5\" height=\"5\" href=\"\(uri)\"/></svg>"
    let twoHrefs = head + "<g id=\"x\"/><image width=\"5\" height=\"5\" href=\"#x\" xlink:href=\"\(uri)\"/></svg>"
    check(SVG.parse(Data(noNS.utf8)) == nil, "a 900 MP image in an image element without a namespace is refused")
    check(SVG.parse(Data(twoHrefs.utf8)) == nil, "a 900 MP image behind a second href is refused")
}

// MARK: Artwork check (helper process, spec §13 render budget)
do {
    /// A PDF whose forms each draw the next one twice (`depth` levels: 2^depth leaf draws).
    func nestedPDF(_ depth: Int) -> Data {
        var objs: [String] = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", ""]
        let first = 4
        for i in 0..<depth {
            let content = i == depth - 1 ? "0 0 10 10 re f" : "q /X Do Q q 1 0 0 1 1 1 cm /X Do Q"
            let res = i == depth - 1 ? "" : "/Resources << /XObject << /X \(first + i + 1) 0 R >> >>"
            objs.append("<< /Type /XObject /Subtype /Form /BBox [0 0 100 100] \(res) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
        }
        objs[2] = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Resources << /XObject << /X \(first) 0 R >> >> /Contents \(objs.count + 1) 0 R >>"
        objs.append("<< /Length 5 >>\nstream\n/X Do\nendstream")
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (i, o) in objs.enumerated() { offsets.append(out.utf8.count); out += "\(i + 1) 0 obj\n\(o)\nendobj\n" }
        let xref = out.utf8.count
        out += "xref\n0 \(objs.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        out += "trailer\n<< /Size \(objs.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }
    let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100mm\" height=\"50mm\" viewBox=\"0 0 200 100\"><rect width=\"200\" height=\"100\" fill=\"#3a6\"/></svg>".utf8)

    // In this process.
    let s = ArtworkCheck.check(svg, page: 1)
    check(s.failure == nil && s.info?.kind == .vector && s.proxy != nil, "check: an SVG is read and drawn")
    if let pdf = s.pdf, let page = Inspector.pdfPage(data: pdf, page: 1) {
        let box = page.getBoxRect(.mediaBox)
        check(abs(box.width - 100 * 72 / 25.4) < 0.01 && abs(box.height - 50 * 72 / 25.4) < 0.01, "check: the SVG's PDF has its natural size")
        check(Inspector.inspect(data: pdf, id: "x")?.kind == .vector, "check: the SVG's PDF is a vector page")
    } else { check(false, "check: an SVG gives a one-page PDF") }
    check(ArtworkCheck.check(nestedPDF(30), page: 1).failure == .tooComplex, "check: forms drawn 2^30 times are too complex")
    check(ArtworkCheck.check(nestedPDF(6), page: 1).failure == nil, "check: forms drawn 64 times are fine")
    check(ArtworkCheck.check(Data("hello".utf8), page: 1).failure == .unreadable, "check: not artwork is unreadable")
    let small = ArtworkCheck.check(pngData(40, 30), page: 1)
    check(small.failure == nil && small.proxy == nil && small.info?.pixelWidth == 40, "check: a small PNG needs no preview copy")
    let big = ArtworkCheck.check(pngData(3000, 1000), page: 1)
    if let p = big.proxy, let size = Inspector.pixelSize(of: p) {
        check(size.0 == 1600 && size.1 == 533, "check: a large PNG gets a 1600 px preview copy")
    } else { check(false, "check: a large PNG gets a preview copy") }
    setenv("REPEATCROP_CHECK_DRAW_MS", "0.000001", 1)
    check(ArtworkCheck.check(svg, page: 1).failure == .tooSlow, "check: a drawing over the time budget is refused")
    unsetenv("REPEATCROP_CHECK_DRAW_MS")

    // Through the helper process (the CLI build run with --check-artwork).
    ArtworkCheck.executable = URL(fileURLWithPath: cliPath)
    let h = ArtworkCheck.runNow(svg, page: 1)
    check(h.failure == nil && h.info == s.info && h.pdf != nil && h.proxy != nil, "helper: an SVG comes back read and drawn")
    check(ArtworkCheck.runNow(nestedPDF(30), page: 1).failure == .tooComplex, "helper: the nested-forms PDF is refused")
    check(ArtworkCheck.runNow(Data("hello".utf8), page: 1).failure == .unreadable, "helper: not artwork is unreadable")
    let raster = ArtworkCheck.runNow(pngData(3000, 1000), page: 1)
    check(raster.failure == nil && raster.proxy != nil && raster.info?.pixelHeight == 1000, "helper: a large PNG comes back with its preview copy")
    setenv("REPEATCROP_CHECK_SECONDS", "0.01", 1)
    check(ArtworkCheck.runNow(svg, page: 1).failure == .tooSlow, "helper: stopped when it takes longer than the time limit")
    unsetenv("REPEATCROP_CHECK_SECONDS")
    // The app's file replaced while it runs (an update): no helper is started.
    let stamp = scratch.appendingPathComponent("stamp")
    try? Data("a".utf8).write(to: stamp)
    let before = ArtworkCheck.fileIdentity(stamp)
    try? FileManager.default.removeItem(at: stamp)
    try? Data("bb".utf8).write(to: stamp)
    check(before != nil && ArtworkCheck.fileIdentity(stamp) != before, "a replaced file has another identity")
    let helper = ArtworkCheck.executable
    ArtworkCheck.executable = Bundle.main.executableURL
    ArtworkCheck.launchIdentity = "not this file"
    check(ArtworkCheck.runNow(pngData(30, 30), page: 1).failure == .appUpdated, "helper: not started when the app's file changed since launch")
    ArtworkCheck.launchIdentity = nil
    ArtworkCheck.executable = helper
    setenv("REPEATCROP_CHECK_MB", "1", 1)
    check(ArtworkCheck.runNow(pngData(3000, 1000), page: 1).failure == .tooLarge, "helper: stopped when it needs more memory than the limit")
    unsetenv("REPEATCROP_CHECK_MB")
    // Every SVG and PDF case still renders the same through the checked sources.
    let out = Data(ArtworkCheck.runNow(svg, page: 1).pdf ?? Data())
    check(String(decoding: out, as: UTF8.self).contains("/Type /Page") || out.count > 100, "helper: the SVG's PDF is a PDF")
}

// App: suggested names for Save (artwork) and Export (artwork or project, then the date).
do {
    let day = Date(timeIntervalSince1970: 1_796_302_800)   // 2026-12-03 13:00 UTC
    let utc = TimeZone(identifier: "UTC")!
    check(ExportName.save(artworkNames: ["Wedding invite.pdf"]) == "Wedding invite", "name: one artwork, extension dropped")
    check(ExportName.save(artworkNames: ["front.png", "back.jpg"]) == "front and back", "name: two artwork joined with 'and'")
    check(ExportName.save(artworkNames: ["a.png", "b.png", "c.png", "d.png"]) == "a and 3 more", "name: three or more")
    check(ExportName.save(artworkNames: ["Card.png", "card.pdf", "Card.svg"]) == "Card", "name: repeated names counted once")
    check(ExportName.save(artworkNames: []) == nil && ExportName.save(artworkNames: ["...", " "]) == nil, "name: none keeps Untitled")
    check(ExportName.save(artworkNames: ["a/b:c\tname.v2.png"]) == "a-b-c name.v2", "name: unsafe characters replaced, other dots kept")
    check(ExportName.save(artworkNames: ["..hidden.png"]) == "hidden", "name: no leading dots")
    let long = "The annual summer garden party invitation for the whole neighborhood final version.png"
    let one = ExportName.save(artworkNames: [long]) ?? ""
    check(one == "The annual summer garden party", "name: a long name trimmed at a word (\(one))")
    let two = ExportName.save(artworkNames: [long, long.replacingOccurrences(of: "The", with: "Our")]) ?? ""
    check(two.count <= ExportName.maxBase && two.contains(" and "), "name: two long names stay under the limit (\(two))")
    check(ExportName.save(artworkNames: [String(repeating: "x", count: 300)])?.count == ExportName.maxPart, "name: a long word cut hard")
    check(ExportName.export(projectName: nil, artworkNames: ["front.png", "back.png"], date: day, timeZone: utc)
          == "front and back 2026-12-03", "export: artwork and date")
    check(ExportName.export(projectName: "Wedding", artworkNames: ["front.png"], date: day, timeZone: utc)
          == "Wedding 2026-12-03", "export: a saved project's name wins")
    check(ExportName.export(projectName: nil, artworkNames: [], date: day, timeZone: utc) == "Sheets 2026-12-03", "export: no artwork")
    check(ExportName.export(projectName: nil, artworkNames: ["card.png"], date: day, timeZone: utc,
                            exists: { $0 == "card 2026-12-03" }) == "card 2026-12-03 13.00", "export: date and time when the date name is taken")
}

// CLI: `repeatcrop skill` carries skills/repeatcrop/SKILL.md and installs it for agents.
do {
    let file = (try? String(contentsOf: root.appendingPathComponent("skills/repeatcrop/SKILL.md"), encoding: .utf8)) ?? ""
    check(SkillCommand.text == file, "skill: the built-in skill matches skills/repeatcrop/SKILL.md (run tools/embed-skill.sh)")
    let printed = cli(["skill"])
    check(printed.code == 0 && String(decoding: printed.out, as: UTF8.self) == file, "skill: prints SKILL.md")
    let home = scratch.appendingPathComponent("home", isDirectory: true)
    try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let env = ["HOME": home.path]
    let claude = home.appendingPathComponent(".claude/skills/repeatcrop/SKILL.md")
    let agents = home.appendingPathComponent(".agents/skills/repeatcrop/SKILL.md")
    let first = cli(["skill", "install"], env: env)
    check(first.code == 0 && (try? String(contentsOf: claude, encoding: .utf8)) == file
          && (try? String(contentsOf: agents, encoding: .utf8)) == file, "skill: install writes both folders (\(first.err))")
    let again = String(decoding: cli(["skill", "install"], env: env).out, as: UTF8.self)
    check(again.components(separatedBy: "up to date").count == 3, "skill: a second install is up to date")
    try? "old".write(to: claude, atomically: true, encoding: .utf8)
    let update = String(decoding: cli(["skill", "install", "--claude"], env: env).out, as: UTF8.self)
    check(update.contains("updated") && !update.contains("Codex"), "skill: --claude updates only Claude Code's copy")
    let project = scratch.appendingPathComponent("proj", isDirectory: true)
    try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    check(cli(["skill", "install", "--codex", "--project", project.path], env: env).code == 0
          && FileManager.default.fileExists(atPath: project.appendingPathComponent(".agents/skills/repeatcrop/SKILL.md").path)
          && !FileManager.default.fileExists(atPath: project.appendingPathComponent(".claude").path), "skill: --codex --project DIR")
    check(cli(["skill", "install", "--project", project.appendingPathComponent("missing").path], env: env).code == 2, "skill: --project needs a folder")
    check(cli(["skill", "install", "--everywhere"], env: env).code == 2 && cli(["skill", "publish"], env: env).code == 2, "skill: unknown options fail")
    let other = home.appendingPathComponent(".claude/skills/repeatcrop/SKILL.md")
    try? "---\nname: something-else\n---\n".write(to: other, atomically: true, encoding: .utf8)
    let refused = cli(["skill", "uninstall", "--claude"], env: env)
    check(refused.code == 2 && FileManager.default.fileExists(atPath: other.path), "skill: uninstall leaves a skill that isn't ours")
    check(cli(["skill", "uninstall", "--codex"], env: env).code == 0
          && !FileManager.default.fileExists(atPath: home.appendingPathComponent(".agents/skills/repeatcrop").path), "skill: uninstall removes the folder")
    check(String(decoding: cli(["--help"]).out, as: UTF8.self).contains("repeatcrop skill"), "skill: listed in --help")

    // Settings ▸ Command Line & Agents uses the same status checks.
    let t = SkillCommand.Target(agent: "test", folder: scratch.appendingPathComponent("status/repeatcrop", isDirectory: true))
    check(SkillCommand.status(t) == .missing, "skill status: missing")
    check((try? SkillCommand.install(t)) == .missing && SkillCommand.status(t) == .current, "skill status: current after install")
    try? "---\nname: repeatcrop\nold\n".write(to: t.file, atomically: true, encoding: .utf8)
    check(SkillCommand.status(t) == .outdated, "skill status: an older version of ours")
    try? "---\nname: other\n".write(to: t.file, atomically: true, encoding: .utf8)
    check(SkillCommand.status(t) == .foreign && (try? SkillCommand.uninstall(t)) == nil, "skill status: not ours, not removed")
    check(CommandLineTool.appPath(URL(fileURLWithPath: "/Applications/RepeatAndCrop.app/Contents/MacOS/RepeatAndCrop")) == "/Applications/RepeatAndCrop.app", "cli: app of a binary")
    check(CommandLineTool.q("/a b/it's") == "'/a b/it'\\''s'", "cli: shell quoting")
    check(CommandLineTool.appleScriptString("say \"hi\" \\") == "say \\\"hi\\\" \\\\", "cli: AppleScript escaping")
}

// The artwork's own turn (§4): drawn turned, CLI --turn, saved, validated, pdf-small.
do {
    // Upright 600 × 400: left half red, right half blue. Turned 90° clockwise, red is on top.
    let url = scratch.appendingPathComponent("halves.png")
    if let ctx = CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 300, y: 0, width: 300, height: 400))
        if let image = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, nil); CGImageDestinationFinalize(dest)
        }
    }
    for (turn, top, bottom) in [(90, "red", "blue"), (270, "blue", "red")] {
        let out = scratch.appendingPathComponent("turn-\(turn).pdf")
        let args = [url.path, "--size", "40x60", "--no-rotate", "--copies", "1", "--marks", "none", "--turn", "\(turn)"]
        let r = cli(args + ["-o", out.path])
        if r.code == 0, let page = CGPDFDocument(out as CFURL)?.page(at: 1),
           let l = try? JSONDecoder().decode(Layout.self, from: cli(args + ["--layout-json"]).out), let item = l.sheets.first?.items.first,
           let img = OutputFormat.raster(page, dpi: Int(4 * 25.4)), let px = img.dataProvider?.data, let b = CFDataGetBytePtr(px) {
            func color(_ xmm: Double, _ ymm: Double) -> String {
                let s = Double(img.width) / 210, o = Int(ymm * s) * img.bytesPerRow + Int(xmm * s) * (img.bitsPerPixel / 8)
                return b[o] > 200 && b[o + 2] < 60 ? "red" : b[o + 2] > 200 && b[o] < 60 ? "blue" : "other"
            }
            let t = color(item.x + item.w / 2, item.y + item.h * 0.25), u = color(item.x + item.w / 2, item.y + item.h * 0.75)
            check(t == top && u == bottom, "turn \(turn): \(top) on top, \(bottom) below: got \(t), \(u)")
            // Turned 90, the 600 × 400 px image is 400 × 600: 40 × 60 mm at 254 dpi, no warning.
            check(l.warnings.isEmpty, "turn \(turn): no low_dpi with the turned pixel size (\(l.warnings))")
        } else { check(false, "turn \(turn): render failed (\(r.code)): \(r.err)") }
    }
    let saved = scratch.appendingPathComponent("turned.repeatcrop")
    _ = cli([url.path, "--turn", "180", "--save-project", saved.path, "--layout-json"])
    let back = try? Project.load(from: saved)
    check(back?.artwork.first?.turn == 180, "--turn is saved in the project")
    check(cli([url.path, "--turn", "45", "--layout-json"]).code != 0, "--turn 45 is refused")
    var bad = LayoutCommand.defaultProject(art: [])
    bad.artwork = [.init(id: "a1", name: "a", source: .init(path: "a.png"), fit: .cover, override: nil, turn: 45)]
    check(!bad.validationErrors().isEmpty, "validate refuses turn 45")
    bad.artwork[0].turn = 270
    check(bad.validationErrors().isEmpty, "validate takes turn 270")
    let json = String(decoding: (try? JSONEncoder().encode(LayoutCommand.defaultProject(art: ["x.png"]))) ?? Data(), as: UTF8.self)
    check(!json.contains("\"turn\""), "no turn is written for an artwork that isn't turned")

    // pdf-small: a 3000 × 1000 photo turned 90 is 1000 × 3000; a 10 × 30 mm box at 254 dpi
    // needs 100 × 300 px (s = 0.1). Unturned it would need s = max(100/3000, 300/1000) = 0.3.
    let wide = pngData(3000, 1000)
    let box = Layout(sheets: [.init(items: [.init(artwork: "a", x: 0, y: 0, w: 10, h: 30, bleed: 0, rotation: 0)])], warnings: [])
    func longSide(_ d: Data?) -> Int {
        let p = d.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        return max(p?[kCGImagePropertyPixelWidth] as? Int ?? 0, p?[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }
    check(longSide(OutputFormat.smaller(["a": wide], layout: box, dpi: 254, sideways: ["a"])["a"]) == 300, "pdf-small uses the turned pixel size")
    check(longSide(OutputFormat.smaller(["a": wide], layout: box, dpi: 254)["a"]) == 900, "pdf-small without a turn")
}

// Auto turn (§6 *Effective turn*): the same landscape halves in a portrait box, no own turn.
do {
    let url = scratch.appendingPathComponent("halves.png")
    let args = [url.path, "--size", "40x60", "--no-rotate", "--copies", "1", "--marks", "none"]
    let on = try? JSONDecoder().decode(Layout.self, from: cli(args + ["--layout-json"]).out)
    let off = try? JSONDecoder().decode(Layout.self, from: cli(args + ["--no-auto-turn", "--layout-json"]).out)
    check(on?.sheets.first?.items.first?.autoTurned == true && on?.warnings.isEmpty == true,
          "auto turn: landscape art in a portrait box is autoTurned, dpi from the turned size")
    check(off.map { $0.sheets[0].items[0].autoTurned == nil && $0.warnings.map(\.code) == [.lowDPI] } == true,
          "--no-auto-turn: not turned, low_dpi from the unturned size")
    let same = try? JSONDecoder().decode(Layout.self, from: cli([url.path, "--size", "60x40", "--no-rotate", "--copies", "1", "--layout-json"]).out)
    check(same?.sheets.first?.items.first?.autoTurned == nil, "auto turn: art with its box's shape isn't turned")
    let own = try? JSONDecoder().decode(Layout.self, from: cli(args + ["--turn", "180", "--layout-json"]).out)
    check(own?.sheets.first?.items.first?.autoTurned == nil, "auto turn: an artwork with its own turn isn't turned again")
    // Drawn like --turn 90: red on top.
    let out = scratch.appendingPathComponent("auto-turn.pdf")
    if cli(args + ["-o", out.path]).code == 0, let page = CGPDFDocument(out as CFURL)?.page(at: 1), let item = on?.sheets.first?.items.first,
       let img = OutputFormat.raster(page, dpi: Int(4 * 25.4)), let px = img.dataProvider?.data, let b = CFDataGetBytePtr(px) {
        func color(_ xmm: Double, _ ymm: Double) -> String {
            let s = Double(img.width) / 210, o = Int(ymm * s) * img.bytesPerRow + Int(xmm * s) * (img.bitsPerPixel / 8)
            return b[o] > 200 && b[o + 2] < 60 ? "red" : b[o + 2] > 200 && b[o] < 60 ? "blue" : "other"
        }
        let t = color(item.x + item.w / 2, item.y + item.h * 0.25), u = color(item.x + item.w / 2, item.y + item.h * 0.75)
        check(t == "red" && u == "blue", "auto turn: drawn turned clockwise, red on top: got \(t), \(u)")
    } else { check(false, "auto turn: render failed") }
    // Saving: written only when off.
    let saved = scratch.appendingPathComponent("no-auto-turn.repeatcrop")
    _ = cli([url.path, "--no-auto-turn", "--save-project", saved.path, "--layout-json"])
    check((try? Project.load(from: saved))?.grid.autoTurn == false, "--no-auto-turn is saved as autoTurn false")
    let json = String(decoding: (try? JSONEncoder().encode(LayoutCommand.defaultProject(art: ["x.png"]))) ?? Data(), as: UTF8.self)
    check(!json.contains("autoTurn"), "autoTurn isn't written while on")
    // pdf-small: an autoTurned item counts its box swapped, like a turned image.
    let wide = pngData(3000, 1000)
    let box = Layout(sheets: [.init(items: [.init(artwork: "a", x: 0, y: 0, w: 10, h: 30, bleed: 0, rotation: 0, autoTurned: true)])], warnings: [])
    let small = OutputFormat.smaller(["a": wide], layout: box, dpi: 254)["a"]
    let p = small.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
    check(max(p?[kCGImagePropertyPixelWidth] as? Int ?? 0, p?[kCGImagePropertyPixelHeight] as? Int ?? 0) == 300, "pdf-small: autoTurned item uses the turned size")
}

// HEIF artwork (§5 *Artwork formats*, §9 no resampling).
do {
    struct FormatCase: Decodable { var name: String; var hex: String?; var text: String?; var format: String? }
    if let data = try? Data(contentsOf: fixtures.appendingPathComponent("artwork-formats.json")),
       let cases = try? JSONDecoder().decode([FormatCase].self, from: data) {
        check(cases.count >= 15, "artwork format cases load")
        for c in cases {
            var bytes = Data(c.text.map { Array($0.utf8) } ?? [])
            if let hex = c.hex {
                var i = hex.startIndex
                while i < hex.endIndex { let j = hex.index(i, offsetBy: 2); bytes.append(UInt8(hex[i..<j], radix: 16)!); i = j }
            }
            let got: String?
            switch Inspector.kind(of: bytes) {
            case .pdf: got = "pdf"
            case .svg: got = "svg"
            case .image: got = Inspector.imageFormat(of: bytes)?.rawValue
            case nil: got = nil
            }
            check(got == c.format, "artwork format: \(c.name): expected \(c.format ?? "null"), got \(got ?? "null")")
        }
    } else { check(false, "spec/fixtures/artwork-formats.json missing; update the spec submodule") }

    /// A HEIC of w × h px stored with EXIF orientation `o`: the stored top half blue, the bottom half red.
    func heic(_ w: Int, _ h: Int, orientation o: Int) -> Data? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: h / 2, width: w, height: h - h / 2))
        let out = NSMutableData()
        guard let image = ctx.makeImage(), let dest = CGImageDestinationCreateWithData(out, "public.heic" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: o] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
    if let photo = heic(640, 400, orientation: 6) {
        check(Inspector.imageFormat(of: photo) == .heif && Project.Artwork.mimeType(of: photo) == "image/heic", "HEIC: sniffed as HEIF, type image/heic")
        let info = Inspector.inspect(data: photo, id: "h")
        check(info?.kind == .raster && info?.pixelWidth == 400 && info?.pixelHeight == 640, "HEIC: raster, upright after orientation 6 (400 × 640)")
        let checked = ArtworkCheck.check(photo, page: 1)
        let proxyFormat = checked.proxy.flatMap { Inspector.imageFormat(of: $0) }
        check(checked.failure == nil && (proxyFormat == .jpeg || proxyFormat == .png), "HEIC: the artwork check returns a JPEG/PNG preview copy")

        let url = scratch.appendingPathComponent("photo.heic")
        try? photo.write(to: url)
        let out = scratch.appendingPathComponent("heic.pdf")
        let args = [url.path, "--size", "40x64", "--no-rotate", "--copies", "1", "--marks", "none"]
        let r = cli(args + ["-o", out.path])
        if r.code == 0, let bytes = try? Data(contentsOf: out), let page = CGPDFDocument(out as CFURL)?.page(at: 1),
           let l = try? JSONDecoder().decode(Layout.self, from: cli(args + ["--layout-json"]).out), let item = l.sheets.first?.items.first,
           let img = OutputFormat.raster(page, dpi: Int(4 * 25.4)), let px = img.dataProvider?.data, let b = CFDataGetBytePtr(px) {
            check(bytes.range(of: Data("/DCTDecode".utf8)) == nil && bytes.range(of: Data("/Image".utf8)) != nil, "HEIC: embedded as a lossless image, not JPEG")
            check(l.warnings.isEmpty, "HEIC: no warnings (\(l.warnings))")
            // Upright (orientation 6 turns it clockwise): the stored top (blue) is on the right.
            func rgb(_ xmm: Double, _ ymm: Double) -> (Int, Int, Int) {
                let s = Double(img.width) / 210, x = Int(xmm * s), y = Int(ymm * s)
                let o = y * img.bytesPerRow + x * (img.bitsPerPixel / 8)
                return (Int(b[o]), Int(b[o + 1]), Int(b[o + 2]))
            }
            let left = rgb(item.x + item.w * 0.25, item.y + item.h / 2), right = rgb(item.x + item.w * 0.75, item.y + item.h / 2)
            check(left.0 > 200 && left.2 < 60 && right.2 > 200 && right.0 < 60, "HEIC: drawn upright, red left, blue right: \(left) \(right)")
        } else { check(false, "HEIC: render failed (\(r.code)): \(r.err)") }

        // pdf-small: a scaled HEIC is always used (the PDF would hold it decoded).
        let layout = Layout(sheets: [.init(items: [.init(artwork: "a", x: 0, y: 0, w: 10, h: 16, bleed: 0, rotation: 0)])], warnings: [])
        let small = OutputFormat.smaller(["a": photo], layout: layout, dpi: 150)["a"] ?? photo
        check(small != photo && Inspector.imageFormat(of: small) == .jpeg, "pdf-small: a HEIC with more pixels than needed becomes a JPEG: \(small.count) bytes, \(String(describing: Inspector.imageFormat(of: small)))")
    } else {
        print("· HEIC encoding isn't available here: HEIC render checks skipped")
    }
}

// Acknowledgements: the About window links to the docs page's section, and that section carries
// the full license text of every package in its table (the web app's About links there too).
do {
    check(Credits.acknowledgements.absoluteString == "https://crop.tombigel.com/docs.html#acknowledgements",
          "acknowledgements: About links to the docs page's section")
    let page = (try? String(contentsOf: root.appendingPathComponent("docs/docs.html"), encoding: .utf8)) ?? ""
    let section = page.components(separatedBy: "<section id=\"acknowledgements\">").dropFirst().first ?? ""
    let body = section.components(separatedBy: "</section>").first ?? ""
    check(!body.isEmpty, "acknowledgements: docs.html has the section")
    let tbody = body.components(separatedBy: "<tbody>").dropFirst().first?.components(separatedBy: "</tbody>").first ?? ""
    let packages = tbody.components(separatedBy: "<tr><td>").dropFirst().compactMap { row -> String? in
        guard let a = row.range(of: "\">"), let b = row.range(of: "</a>") else { return nil }
        return String(row[a.upperBound..<b.lowerBound])
    }
    check(packages.count >= 6, "acknowledgements: the web app's packages are listed (\(packages.count))")
    for name in packages {
        check(body.contains("<summary>\(name)</summary><pre>"), "acknowledgements: docs.html has the full license text for \(name)")
    }
    check(body.contains("Adobe Core 14 AFM") && body.contains("zlib (pako"), "acknowledgements: the AFM and zlib texts are there")
}

print(failures == 0 ? "✓ \(passed) checks passed" : "✗ \(failures) failed, \(passed) passed")
exit(failures == 0 ? 0 : 1)

