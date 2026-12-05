// Settings ▸ Command Line & Agents: check that `repeatcrop` runs this app and add it when it's missing,
// and install, update or remove the agent skill for Claude Code and for Codex and other agents.

import AppKit
import SwiftUI

struct CommandLinePane: View {
    @State private var cli: CommandLineTool.State = .checking
    @State private var shell: CommandLineTool.ShellView?
    @State private var working = false
    @State private var cliMessage: String?
    @State private var skills: [SkillCommand.Status] = SkillCommand.targets().map(SkillCommand.status)
    @State private var plugin = SkillCommand.claudePluginInstalled
    @State private var skillMessage: String?
    @State private var copied = false

    private let targets = SkillCommand.targets()
    static let pluginCommand = "/plugin install repeatcrop --marketplace tombigel/RepeatAndCrop"

    var body: some View {
        Form {
            Section {
                cliRow
                if let cliMessage {
                    Text(verbatim: cliMessage).font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                Text("Command line")
            } footer: {
                Text("Run the same layouts from Terminal or a script: `repeatcrop card.png --size 85x55 -o sheet.pdf`. `rnc` is a shorter name for it.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                ForEach(Array(targets.enumerated()), id: \.offset) { i, t in
                    skillRow(t, status: skills[i], plugin: i == 0 && plugin)
                }
                if let skillMessage {
                    Text(verbatim: skillMessage).font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude Code plugin")
                        Text("Or install it as a plugin, kept up to date: copy this and paste it in Claude Code.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text(verbatim: Self.pluginCommand).font(.callout.monospaced()).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.pluginCommand, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    }
                    .help("Copy the command; paste it in Claude Code to install the skill as a plugin, kept up to date")
                }
            } header: {
                Text("AI agents")
            } footer: {
                Text("The skill teaches AI agents the options and the traps (bleed, marks for a guillotine), so they make the sheet you asked for. Agents run it through the command line above. [How to set up agents](https://tombigel.github.io/RepeatAndCrop/docs.html#agents)")
                .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await check() }
    }

    // MARK: Command line

    @ViewBuilder private var cliRow: some View {
        HStack(alignment: .top, spacing: 10) {
            statusIcon(ok: { if case .thisApp = cli { return true } else { return false } }(),
                       warn: { if case .otherCopy = cli { return true } else { return false } }())
            VStack(alignment: .leading, spacing: 2) {
                switch cli {
                case .checking:
                    Text("Checking…")
                case .thisApp(let path):
                    Text("repeatcrop is on your PATH")
                    Text(verbatim: path).font(.callout).foregroundStyle(.secondary)
                case .otherCopy(let path, let target):
                    Text("repeatcrop on your PATH runs another copy of the app")
                    Text(verbatim: "\(path) → \(target)").font(.callout).foregroundStyle(.secondary)
                case .missing:
                    Text("repeatcrop isn't on your PATH")
                    Text(verbatim: missingDetail).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if case .missing = cli {
                Button("Add to PATH") { installCLI() }.disabled(working || shell == nil)
                    .help("Link repeatcrop and rnc to this app in a folder on your PATH")
            } else if case .checking = cli {
                ProgressView().controlSize(.small)
            } else {
                Button("Check Again") { Task { await check() } }.disabled(working)
            }
        }
    }

    /// Where Add to PATH will put the link, when we know.
    private var missingDetail: String {
        let base = "The command is inside this app. Add it to your PATH so Terminal, scripts and AI agents can run it"
        guard let shell else { return base + "." }
        let dir = CommandLineTool.linkFolder(shell) ?? "/usr/local/bin"
        return base + ": this links repeatcrop and rnc in \(SkillCommand.display(URL(fileURLWithPath: dir)))."
    }

    private func check() async {
        cli = .checking
        let view = await Task.detached { CommandLineTool.shellView() }.value
        shell = view
        cli = CommandLineTool.state(view)
        refreshSkills()
    }

    private func installCLI() {
        guard let shell else { return }
        working = true
        defer { working = false }
        do {
            let dir = try CommandLineTool.install(shell)
            cliMessage = "Added repeatcrop and rnc to \(dir). Open a new Terminal window to use them."
        } catch {
            cliMessage = error.localizedDescription
        }
        Task { await check() }
    }

    // MARK: Skill

    @ViewBuilder private func skillRow(_ t: SkillCommand.Target, status: SkillCommand.Status, plugin: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            statusIcon(ok: status == .current || (status == .missing && plugin), warn: status == .outdated || status == .foreign)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: t.agent)
                Text(verbatim: detail(t, status: status, plugin: plugin)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            switch status {
            case .missing:
                Button("Install") { act { try SkillCommand.install(t) } }
            case .outdated:
                Button("Update") { act { try SkillCommand.install(t) } }
                Button("Remove") { act { try SkillCommand.uninstall(t) } }
            case .current:
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.file]) }
                Button("Remove") { act { try SkillCommand.uninstall(t) } }
            case .foreign:
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.file]) }
            }
        }
    }

    private func detail(_ t: SkillCommand.Target, status: SkillCommand.Status, plugin: Bool) -> String {
        let folder = SkillCommand.display(t.folder)
        switch status {
        case .missing: return plugin ? "Installed as a plugin" : "Not installed (\(folder))"
        case .current: return plugin ? "Installed in \(folder), and as a plugin: remove one" : "Installed, this version (\(folder))"
        case .outdated: return "An older version is installed (\(folder))"
        case .foreign: return "Another skill named repeatcrop is in \(folder)"
        }
    }

    private func act(_ change: () throws -> Void) {
        do { try change(); skillMessage = nil } catch { skillMessage = error.localizedDescription }
        refreshSkills()
    }

    private func refreshSkills() {
        skills = targets.map(SkillCommand.status)
        plugin = SkillCommand.claudePluginInstalled
    }

    private func statusIcon(ok: Bool, warn: Bool) -> some View {
        Image(systemName: ok ? "checkmark.circle.fill" : warn ? "exclamationmark.triangle.fill" : "circle.dashed")
            .foregroundStyle(ok ? Color.green : warn ? Color.orange : Color.secondary)
            .imageScale(.large)
            .accessibilityHidden(true)
    }
}
