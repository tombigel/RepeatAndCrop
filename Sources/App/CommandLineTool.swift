// Settings ▸ Command Line & Agents: is `repeatcrop` on the user's PATH, and does it run this app?
// Homebrew links it for the cask; otherwise the app links `repeatcrop` and `rnc` to its own
// binary in a folder on the PATH, asking for an administrator password only when no such
// folder is writable.

import AppKit

enum CommandLineTool {
    static let names = ["repeatcrop", "rnc"]

    enum State: Equatable {
        case checking
        case thisApp(path: String)
        case otherCopy(path: String, target: String)
        case missing
    }

    /// This app's binary, with symlinks resolved.
    static var executable: URL {
        (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    }

    /// The PATH and the `repeatcrop` a login shell sees (the app's own PATH is launchd's, not the Terminal's).
    struct ShellView { var path: [String]; var found: String? }

    static func shellView() -> ShellView {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 }
            ?? getpwuid(getuid()).flatMap { $0.pointee.pw_shell.map { String(cString: $0) } }
            ?? "/bin/zsh"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-l", "-c", "printf '%s\\n' \"$PATH\"; command -v repeatcrop || true"]
        p.standardInput = FileHandle.nullDevice
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        var lines: [String] = []
        if (try? p.run()) != nil {
            // A login shell that waits for input or takes too long is stopped.
            let deadline = DispatchTime.now() + 5
            DispatchQueue.global().asyncAfter(deadline: deadline) { if p.isRunning { p.terminate() } }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        }
        var path = lines.first.map { $0.split(separator: ":").map(String.init) } ?? []
        if path.isEmpty { path = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] }
        var found = lines.dropFirst().last(where: { $0.hasPrefix("/") })
        if found == nil {
            found = path.map { ($0 as NSString).appendingPathComponent("repeatcrop") }
                .first { FileManager.default.isExecutableFile(atPath: $0) }
        }
        return ShellView(path: path, found: found)
    }

    static func state(_ view: ShellView) -> State {
        guard let found = view.found else { return .missing }
        let target = URL(fileURLWithPath: found).resolvingSymlinksInPath()
        if target.path == executable.path { return .thisApp(path: found) }
        return .otherCopy(path: found, target: appPath(target) ?? target.path)
    }

    /// `/Applications/RepeatAndCrop.app` for a binary inside it.
    static func appPath(_ binary: URL) -> String? {
        var url = binary
        while url.path != "/" {
            if url.pathExtension == "app" { return url.path }
            url.deleteLastPathComponent()
        }
        return nil
    }

    /// Where to put the links: the first folder on the PATH the user can write to, in this order.
    static func linkFolder(_ view: ShellView) -> String? {
        let home = SkillCommand.home().path
        let preferred = ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/bin"]
        return preferred.first { dir in
            view.path.contains(dir) && FileManager.default.isWritableFile(atPath: dir)
        }
    }

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Links `repeatcrop` and `rnc` to this app. Replaces only links (never other files).
    static func install(_ view: ShellView) throws -> String {
        let exe = executable.path
        if let dir = linkFolder(view) {
            for name in names {
                let link = (dir as NSString).appendingPathComponent(name)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: link) {
                    guard attrs[.type] as? FileAttributeType == .typeSymbolicLink else {
                        throw Failure(message: "\(link) is a file, not a link; remove it first.")
                    }
                    try FileManager.default.removeItem(atPath: link)
                }
                try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: exe)
            }
            return dir
        }
        // No writable folder on the PATH: /usr/local/bin, with the administrator's password.
        let dir = "/usr/local/bin"
        let links = names.map { "\(dir)/\($0)" }
        let guardFiles = links.map { "{ [ ! -e \(q($0)) ] || [ -L \(q($0)) ]; }" }.joined(separator: " && ")
        let commands = "mkdir -p \(q(dir)) && \(guardFiles) && " + links.map { "ln -sfh \(q(exe)) \(q($0))" }.joined(separator: " && ")
        let script = "do shell script \"\(appleScriptString(commands))\" with prompt \"Repeat & Crop wants to add the repeatcrop command to \(dir).\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? Int) == -128 { throw Failure(message: "Cancelled.") }
            throw Failure(message: (error[NSAppleScript.errorMessage] as? String) ?? "Couldn't add the command.")
        }
        return dir
    }

    /// Single-quoted for the shell.
    static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    /// Escaped for an AppleScript string literal.
    static func appleScriptString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
