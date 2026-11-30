// Entry point. With arguments, or when run as `repeatcrop` / `rnc` (the names
// Homebrew links), this binary is the command line; otherwise it is the app.
// Command-line options: see CLI.swift (or run with --help).

import AppKit

let cliArgs = CommandLine.arguments.dropFirst().filter {
    !$0.hasPrefix("-psn_") && !$0.hasPrefix("-NS") && !$0.hasPrefix("-Apple")
}
let invokedAs = URL(fileURLWithPath: CommandLine.arguments.first ?? "").lastPathComponent

if !cliArgs.isEmpty || CLI.commandNames.contains(invokedAs) {
    exit(CLI.run(Array(cliArgs)))
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.regular)
app.run()
