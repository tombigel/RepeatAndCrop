// Entry point. With arguments, or when run as `repeatcrop` / `rnc` (the names
// Homebrew links), this binary is the command line; otherwise it is the app.
// Command-line options: see CLI.swift (or run with --help).

import AppKit
import SwiftUI

let cliArgs = CommandLine.arguments.dropFirst().filter {
    !$0.hasPrefix("-psn_") && !$0.hasPrefix("-NS") && !$0.hasPrefix("-Apple")
}
// The artwork-check helper (ArtworkCheck.swift): hidden, run by the app itself.
if CommandLine.arguments.dropFirst().first == ArtworkCheck.helperFlag {
    exit(ArtworkCheck.helperMain(Array(CommandLine.arguments.dropFirst(2))))
}

let invokedAs = URL(fileURLWithPath: CommandLine.arguments.first ?? "").lastPathComponent

if !cliArgs.isEmpty || CLI.commandNames.contains(invokedAs) {
    exit(CLI.run(Array(cliArgs)))
}

RepeatAndCropApp.main()
