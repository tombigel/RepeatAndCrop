import Foundation

enum AppVersion {
    /// The app's marketing version from Info.plist, or "dev" when run outside a bundle.
    static var string: String {
        bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// The app bundle, also when the binary runs through a link (Homebrew's `repeatcrop` and
    /// `rnc`, Settings ▸ Add to PATH): there `Bundle.main` is the link's folder, not the app.
    private static var bundle: Bundle? {
        if Bundle.main.bundleIdentifier != nil { return Bundle.main }
        guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        // …/RepeatAndCrop.app/Contents/MacOS/RepeatAndCrop
        let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return app.pathExtension == "app" ? Bundle(url: app) : nil
    }
}
