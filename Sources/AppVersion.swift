import Foundation

enum AppVersion {
    /// The app's marketing version from Info.plist, or "dev" when run outside a bundle.
    static var string: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
