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
        return targets(claude: claude, codex: codex, in: base)
    }

    static func home() -> URL {
        if let h = ProcessInfo.processInfo.environment["HOME"], !h.isEmpty { return URL(fileURLWithPath: h, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    // MARK: One target (shared with Settings ▸ Command Line & Agents)

    enum Status: Equatable {
        case missing, current, outdated
        case foreign   // a skill named repeatcrop that isn't ours
    }

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func isOurs(_ text: String) -> Bool { text.hasPrefix("---") && text.contains("\nname: \(name)\n") }

    static func status(_ t: Target) -> Status {
        guard let data = try? Data(contentsOf: t.file) else { return .missing }
        if data == Data(text.utf8) { return .current }
        return isOurs(String(decoding: data, as: UTF8.self)) ? .outdated : .foreign
    }

    /// Writes the skill; returns the status it replaced.
    @discardableResult
    static func install(_ t: Target) throws -> Status {
        let before = status(t)
        guard before != .current else { return before }
        try FileManager.default.createDirectory(at: t.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: t.file, options: .atomic)
        return before
    }

    /// Removes the skill and its folder when nothing else is in it. Refuses a skill that isn't ours.
    @discardableResult
    static func uninstall(_ t: Target) throws -> Bool {
        let s = status(t)
        if s == .missing { return false }
        if s == .foreign { throw Failure(message: "\(display(t.file)) isn't the Repeat & Crop skill; left as it is") }
        try FileManager.default.removeItem(at: t.file)
        let rest = (try? FileManager.default.contentsOfDirectory(atPath: t.folder.path)) ?? []
        if rest.allSatisfy({ $0 == ".DS_Store" }) { try? FileManager.default.removeItem(at: t.folder) }
        return true
    }

    /// The default targets: for the user, or for one project folder.
    static func targets(claude: Bool = true, codex: Bool = true, in base: URL? = nil) -> [Target] {
        let root = base ?? home()
        var targets: [Target] = []
        if claude { targets.append(Target(agent: "Claude Code", folder: root.appendingPathComponent(".claude/skills/\(name)", isDirectory: true))) }
        if codex { targets.append(Target(agent: "Codex and other agents", folder: root.appendingPathComponent(".agents/skills/\(name)", isDirectory: true))) }
        return targets
    }

    /// Whether Claude Code has the skill as a plugin (`repeatcrop@repeat-and-crop`).
    static var claudePluginInstalled: Bool {
        let file = home().appendingPathComponent(".claude/plugins/installed_plugins.json")
        guard let data = try? Data(contentsOf: file) else { return false }
        return String(decoding: data, as: UTF8.self).contains("\"\(name)@repeat-and-crop\"")
    }

    // MARK: CLI

    static func install(_ targets: [Target]) -> Int32 {
        var code: Int32 = 0
        for t in targets {
            do {
                switch try install(t) {
                case .current: print("\(t.agent): up to date, \(display(t.file))")
                case .missing: print("\(t.agent): installed, \(display(t.file))")
                case .outdated, .foreign: print("\(t.agent): updated, \(display(t.file))")
                }
            } catch {
                code = CLI.fail("\(display(t.file)): \(error.localizedDescription)")
            }
        }
        return code
    }

    static func uninstall(_ targets: [Target]) -> Int32 {
        var code: Int32 = 0
        for t in targets {
            do {
                print(try uninstall(t) ? "\(t.agent): removed, \(display(t.folder))" : "\(t.agent): not installed, \(display(t.folder))")
            } catch {
                code = CLI.fail(error.localizedDescription)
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
