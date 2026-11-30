// Command-line interface. The grammar is defined in the spec (spec/SPEC.md §10);
// options that are not implemented yet say so and exit with code 2.

import Foundation

enum CLI {
    /// Names under which the binary acts as the CLI even without arguments.
    static let commandNames: Set<String> = ["repeatcrop", "rnc"]

    static let usage = """
    usage: repeatcrop ART... [options] -o sheet.pdf
           repeatcrop --project job.repeatcrop.json [options] -o sheet.pdf

    Available now
      --validate FILE         check a .repeatcrop.json project file against the API
      --version               print the version
      --help                  show this help

    Coming next (see spec/SPEC.md §10 for the full grammar)
      --sheet, --size, --per-sheet, --bleed, --copies, --marks, ...
      --layout-json, --marks-json, --save-project, --strict
      presets list|add|delete|hide|show|export|import
    """

    static func run(_ args: [String]) -> Int32 {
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
            guard args.count == 2 else { return fail("--validate takes one file") }
            return validate(path: args[1])
        default:
            return fail("'\(first)' is not implemented yet; run repeatcrop --help")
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
}
