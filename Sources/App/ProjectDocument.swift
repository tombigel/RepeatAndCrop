// The project as a document (open, save, autosave, undo come from DocumentGroup).
// Stored as the spec's project JSON with artwork embedded. The ZIP package from the
// UX direction comes with its spec change.

import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let repeatCropProject = UTType(exportedAs: "com.tombigel.repeatcrop.project", conformingTo: .data)
}

struct ProjectDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.repeatCropProject, .json] }
    static var writableContentTypes: [UTType] { [.repeatCropProject] }

    var project: Project
    /// Entries of the package this document was read from (§4), by name.
    var archive: [String: Data] = [:]

    init() {
        project = AppDefaults.newProject()
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        guard data.count <= ProjectPackage.maxTotalBytes else { throw ProjectError(message: "The project is larger than 1 GB.") }
        if ProjectPackage.isPackage(data) {
            do {
                (project, archive) = try ProjectPackage.read(data)
            } catch let e as ProjectPackage.Failure {
                throw ProjectError(message: e.message.prefix(1).uppercased() + e.message.dropFirst() + ".")
            }
            return
        }
        guard data.count <= Project.maxFileBytes else {
            throw ProjectError(message: "The project is larger than \(Project.maxFileBytes / 1024 / 1024) MB.")
        }
        project = try Project.decode(data)
    }

    /// Saves a package (§4): every embedded artwork stored under `artwork/`; linked
    /// artwork (a path that isn't in the package) stays a link.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let archive = self.archive
        let (packed, entries) = ProjectPackage.embed(project, bytes: { art in
            if let path = art.source.path, let entry = archive[path] { return entry }
            return art.source.data.flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
        }, isLinked: { art in art.source.data == nil && art.source.path.map { archive[$0] == nil } ?? false })
        return FileWrapper(regularFileWithContents: ProjectPackage.write(project: packed, entries: entries))
    }
}

extension Project.Artwork {
    /// MIME type for embedding, from the bytes (spec §4 `source.type`).
    static func mimeType(of data: Data) -> String? {
        switch Inspector.kind(of: data) {
        case .pdf: return "application/pdf"
        case .svg: return "image/svg+xml"
        case .image:
            switch Inspector.imageFormat(of: data) {
            case .jpeg: return "image/jpeg"
            case .png: return "image/png"
            case .heif: return data.dropFirst(8).prefix(4).elementsEqual("heic".utf8) ? "image/heic" : "image/heif"
            case nil: return nil
            }
        case nil: return nil
        }
    }
}
