#if os(macOS)
import AppKit
import MusikEngine
import UniformTypeIdentifiers

/// Ablage-Menü: Neu, Öffnen, Sichern, Sichern unter. Merkt sich die Datei des Projekts,
/// damit ⌘S ohne Nachfrage in dieselbe Datei schreibt. (Zusätzlich sichert die App laufend automatisch.)
@MainActor
enum ProjectFiles {
    static func newProject(_ session: Session) {
        session.load(Project())
        session.documentURL = nil
    }

    static func open(_ session: Session) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "NIOnode-Projekt öffnen"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            session.load(try Project.load(from: url))
            session.documentURL = url
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            alert("Konnte „\(url.lastPathComponent)“ nicht öffnen", error)
        }
    }

    static func save(_ session: Session) {
        guard let url = session.documentURL else { return saveAs(session) }
        write(session, to: url)
    }

    static func saveAs(_ session: Session) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = session.documentURL?.lastPathComponent ?? "Projekt.json"
        panel.message = "Projekt sichern unter"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(session, to: url)
    }

    private static func write(_ session: Session, to url: URL) {
        do {
            try session.project.save(to: url)
            session.documentURL = url
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            alert("Konnte nicht sichern", error)
        }
    }

    private static func alert(_ title: String, _ error: Error) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = error.localizedDescription
        a.runModal()
    }
}
#endif
