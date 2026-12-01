// Finds and reads artwork bytes (spec/SPEC.md §4 `source`, §13 limits and paths).

import Foundation

enum ArtworkLoader {
    /// Resolves a project-relative path. Refuses absolute paths, `~`, `..` and
    /// anything that ends up outside the project folder after following links (§13).
    static func resolve(_ path: String, in folder: URL) -> URL? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\0") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.contains(where: { $0 == ".." }) else { return nil }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        let url = base.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(base.path.hasSuffix("/") ? base.path : base.path + "/") else { return nil }
        return url
    }

    /// The path of `file` relative to `folder`, or nil when it is not inside it.
    static func relativePath(of file: URL, to folder: URL) -> String? {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path
        let target = file.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard target.hasPrefix(prefix) else { return nil }
        return String(target.dropFirst(prefix.count))
    }

    /// The artwork's bytes: embedded data, a file the user named (`explicit`), or a
    /// path relative to the project folder. Nil when it cannot be read.
    static func data(for art: Project.Artwork, projectFolder: URL?, explicit: [String: URL], archive: [String: Data] = [:]) -> Data? {
        if let path = art.source.path, let entry = archive[path] { return entry }
        if let b64 = art.source.data {
            guard b64.utf8.count <= ArtworkLimits.maxFileBytes / 3 * 4 + 4 else { return nil }
            return Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
        }
        if let url = explicit[art.id] { return Inspector.read(url: url) }
        guard let path = art.source.path, let folder = projectFolder, let url = resolve(path, in: folder) else { return nil }
        return Inspector.read(url: url)
    }
}
