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

/// A rendered PDF for Export.
struct PDFFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension Project.Artwork {
    /// MIME type for embedding, from the bytes (spec §4 `source.type`).
    static func mimeType(of data: Data) -> String? {
        switch Inspector.kind(of: data) {
        case .pdf: return "application/pdf"
        case .svg: return "image/svg+xml"
        case .image:
            if data.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
            if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
            if data.starts(with: [0x47, 0x49, 0x46]) { return "image/gif" }
            if data.starts(with: [0x42, 0x4D]) { return "image/bmp" }
            if data.count > 12, data[8..<12].elementsEqual("WEBP".utf8) { return "image/webp" }
            return nil
        case nil: return nil
        }
    }
}
