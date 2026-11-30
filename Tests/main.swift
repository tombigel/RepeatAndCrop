// Tests (no Xcode needed): run ./Tests/run.sh
// Today: every conformance fixture's project and expected layout decode and validate.
// Next: run each fixture through the layout engine and compare (spec/SPEC.md §12).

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
        let data = try Data(contentsOf: dir.appendingPathComponent("expected-layout.json"))
        let layout = try JSONDecoder().decode(Layout.self, from: data)
        check(!layout.sheets.isEmpty, "\(name): expected layout has no sheets")
    } catch {
        check(false, "\(name): expected-layout.json: \(error)")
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
