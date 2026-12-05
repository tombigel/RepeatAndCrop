// Restart: quit, then open the app again from the same place (after an update, that is
// the new version). Quitting goes through the normal path, so documents are saved and
// windows come back as they were.

import AppKit

@MainActor
enum AppRestart {
    private static var observer: NSObjectProtocol?
    /// When Restart was chosen. If quitting is canceled (in a save dialog), a quit much
    /// later is an ordinary quit and doesn't reopen the app.
    nonisolated(unsafe) private static var requested: Date?

    static func restart() {
        requested = Date()
        if observer == nil {
            // Start the reopener only once the app is really quitting.
            observer = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                              object: nil, queue: nil) { _ in
                if let r = requested, Date().timeIntervalSince(r) < 120 { reopenAfterExit() }
            }
        }
        NSApp.terminate(nil)
    }

    /// A small shell waits for this process to end, then opens the app bundle again.
    private nonisolated static func reopenAfterExit() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let bundle = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The path is passed as an argument, never put into the script text.
        task.arguments = ["-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"", bundle]
        try? task.run()
    }
}
