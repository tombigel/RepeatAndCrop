// Who made the app and where to find it: the About panel, the Help menu's links and the
// Help window's footer. The same pieces as in Choose With, so the apps feel like a family.

import AppKit

enum Credits {
    static let appName = "Repeat & Crop"
    static let author = "Tom Bigelajzen"
    static let websiteName = "tombigel.com"
    static let website = URL(string: "https://tombigel.com")!
    static let homePage = URL(string: "https://crop.tombigel.com/")!
    /// The docs on the website, at a section (`docs.html#bleed`); by default the Mac app's part.
    static func docs(_ section: String? = "mac") -> URL {
        URL(string: "https://crop.tombigel.com/docs.html" + (section.map { "#" + $0 } ?? ""))!
    }
    /// Credits for third-party code and assets, with the full license texts: the docs page's section,
    /// the same one the docs menu links to.
    static var acknowledgements: URL { docs("acknowledgements") }
    static let repo = URL(string: "https://github.com/tombigel/RepeatAndCrop")!
    static let releaseNotes = URL(string: "https://github.com/tombigel/RepeatAndCrop/releases")!
    static let bugReport = URL(string: "https://github.com/tombigel/RepeatAndCrop/issues/new?template=bug_report.yml")!
    static let featureRequest = URL(string: "https://github.com/tombigel/RepeatAndCrop/issues/new?template=feature_request.yml")!

    static var version: String { AppVersion.string }
    static var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© 2026 \(author)"
    }

    static func open(_ url: URL) { NSWorkspace.shared.open(url) }

    /// The standard macOS About window, with the app's own name and the author credit.
    @MainActor static func showAboutPanel() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: appName,
            .credits: aboutCredits(),
        ])
    }

    private static func aboutCredits() -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 11)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]
        let text = NSMutableAttributedString(string: "Made by \(author)\n", attributes: plain)
        text.append(NSAttributedString(string: websiteName, attributes: [.font: font, .link: website, .paragraphStyle: para]))
        text.append(NSAttributedString(string: " · ", attributes: plain))
        text.append(NSAttributedString(string: "GitHub", attributes: [.font: font, .link: repo, .paragraphStyle: para]))
        text.append(NSAttributedString(string: " · ", attributes: plain))
        text.append(NSAttributedString(string: "Acknowledgements", attributes: [.font: font, .link: acknowledgements, .paragraphStyle: para]))
        return text
    }
}
