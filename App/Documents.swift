import MusikEngine
import SwiftUI
import UniformTypeIdentifiers

/// Projektdatei (JSON) für Öffnen/Speichern – z. B. in iCloud Drive, um auf dem iPhone weiterzuarbeiten.
struct ProjectDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var project: Project

    init(project: Project) { self.project = project }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        project = try Project.decode(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try project.jsonData())
    }
}

struct WAVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.wav] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
