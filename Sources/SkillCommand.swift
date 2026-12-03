// `repeatcrop skill`: the agent skill (skills/repeatcrop/SKILL.md) that matches this
// version, built into the binary by tools/embed-skill.sh. It prints it, or installs it
// where Claude Code (`.claude/skills`) and Codex and other Agent Skills agents
// (`.agents/skills`) look for skills, for the user or for one project.

import Foundation

enum SkillCommand {
    static let usage = """
    repeatcrop skill                     print the agent skill (SKILL.md)
    repeatcrop skill install [--claude] [--codex] [--project [DIR]]
    repeatcrop skill uninstall [--claude] [--codex] [--project [DIR]]
                                         for you (~/.claude/skills, ~/.agents/skills) or one project;
                                         --claude or --codex for one agent only (default: both)
    """

    static let name = "repeatcrop"
    static var text: String { SkillText.markdown + "\n" }

    struct Target {
        let agent: String
        let folder: URL   // …/skills/repeatcrop
        var file: URL { folder.appendingPathComponent("SKILL.md") }
    }

    static func run(_ args: [String]) throws -> Int32 {
        guard let action = args.first else {
            FileHandle.standardOutput.write(Data(text.utf8))
            return 0
        }
        switch action {
        case "install", "uninstall":
            let targets = try parseTargets(Array(args.dropFirst()))
            return action == "install" ? install(targets) : uninstall(targets)
        case "--help", "-h":
            print(usage)
            return 0
        default:
            throw CLI.Failure("unknown skill command '\(action)'\n\(usage)")
        }
    }

    static func parseTargets(_ args: [String]) throws -> [Target] {
        var claude = false, codex = false
        var base: URL?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--claude": claude = true
            case "--codex": codex = true
            case "--project":
                let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                if i + 1 < args.count, !args[i + 1].hasPrefix("-") {
                    i += 1
                    base = URL(fileURLWithPath: args[i], isDirectory: true, relativeTo: cwd).standardizedFileURL
                    var isDir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: base!.path, isDirectory: &isDir), isDir.boolValue else {
                        throw CLI.Failure("\(args[i]): not a folder")
                    }
                } else {
                    base = cwd
                }
            default:
                throw CLI.Failure("unknown option '\(args[i])'\n\(usage)")
            }
            i += 1
        }
        if !claude && !codex { claude = true; codex = true }
        let root = base ?? home()
        var targets: [Target] = []
        if claude { targets.append(Target(agent: "Claude Code", folder: root.appendingPathComponent(".claude/skills/\(name)", isDirectory: true))) }
        if codex { targets.append(Target(agent: "Codex and other agents", folder: root.appendingPathComponent(".agents/skills/\(name)", isDirectory: true))) }
        return targets
    }

    static func home() -> URL {
        if let h = ProcessInfo.processInfo.environment["HOME"], !h.isEmpty { return URL(fileURLWithPath: h, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static func install(_ targets: [Target]) -> Int32 {
        let data = Data(text.utf8)
        var code: Int32 = 0
        for t in targets {
            let old = try? Data(contentsOf: t.file)
            if old == data {
                print("\(t.agent): up to date, \(display(t.file))")
                continue
            }
            do {
                try FileManager.default.createDirectory(at: t.folder, withIntermediateDirectories: true)
                try data.write(to: t.file, options: .atomic)
                print("\(t.agent): \(old == nil ? "installed" : "updated"), \(display(t.file))")
            } catch {
                code = CLI.fail("\(display(t.file)): \(error.localizedDescription)")
            }
        }
        return code
    }

    static func uninstall(_ targets: [Target]) -> Int32 {
        var code: Int32 = 0
        for t in targets {
            guard let old = try? String(contentsOf: t.file, encoding: .utf8) else {
                print("\(t.agent): not installed, \(display(t.folder))")
                continue
            }
            // Only remove our own skill: its frontmatter names it.
            guard old.hasPrefix("---"), old.contains("\nname: \(name)\n") else {
                code = CLI.fail("\(display(t.file)) isn't the Repeat & Crop skill; left as it is")
                continue
            }
            do {
                try FileManager.default.removeItem(at: t.file)
                let rest = (try? FileManager.default.contentsOfDirectory(atPath: t.folder.path)) ?? []
                if rest.allSatisfy({ $0 == ".DS_Store" }) { try? FileManager.default.removeItem(at: t.folder) }
                print("\(t.agent): removed, \(display(t.folder))")
            } catch {
                code = CLI.fail("\(display(t.file)): \(error.localizedDescription)")
            }
        }
        return code
    }

    /// The path with the home folder shown as ~.
    static func display(_ url: URL) -> String {
        let p = url.path, h = home().path
        return p.hasPrefix(h + "/") ? "~" + p.dropFirst(h.count) : p
    }
}
