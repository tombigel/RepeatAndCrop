// Tests (no Xcode needed): run ./Tests/run.sh
// Every conformance fixture's project decodes and validates, and its layout and
// marks match the expected output (spec/SPEC.md §12).

import Foundation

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
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= tolerance + 1e-9 }

func compareLayout(_ name: String, _ actual: Layout, _ expected: Layout) {
    check(actual.sheets.count == expected.sheets.count, "\(name): \(actual.sheets.count) sheets, expected \(expected.sheets.count)")
    for (s, sheet) in expected.sheets.enumerated() where s < actual.sheets.count {
        let items = actual.sheets[s].items
        check(items.count == sheet.items.count, "\(name): sheet \(s) has \(items.count) items, expected \(sheet.items.count)")
        for (i, e) in sheet.items.enumerated() where i < items.count {
            let a = items[i]
            let ok = a.artwork == e.artwork && a.rotation == e.rotation
                && near(a.x, e.x) && near(a.y, e.y) && near(a.w, e.w) && near(a.h, e.h) && near(a.bleed, e.bleed)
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
    .filter { !$0.hasPrefix(".") && $0 != "README.md" }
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

print(failures == 0 ? "✓ \(passed) checks passed" : "✗ \(failures) failed, \(passed) passed")
exit(failures == 0 ? 0 : 1)
