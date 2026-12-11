import MusikEngine
import SwiftUI

@main
struct MusikappApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var session = Session(audio: AudioEngine())

    var body: some Scene {
        WindowGroup("NIOnode") {
            ContentView()
                .environment(session)
                .preferredColorScheme(.dark)
                #if DEBUG && os(macOS)
                .task { DebugSnapshot.runIfRequested(session: session) }
                #endif
        }
        .defaultSize(width: 1440, height: 900)
        .commands {
            #if os(macOS)
            CommandGroup(replacing: .newItem) {
                Button("Neues Projekt") { ProjectFiles.newProject(session) }
                    .keyboardShortcut("n")
                Button("Öffnen …") { ProjectFiles.open(session) }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Sichern") { ProjectFiles.save(session) }
                    .keyboardShortcut("s")
                Button("Sichern unter …") { ProjectFiles.saveAs(session) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
            #endif
            CommandGroup(replacing: .undoRedo) {
                Button("Rückgängig") { session.undo() }
                    .keyboardShortcut("z")
                    .disabled(!session.canUndo)
                Button("Wiederholen") { session.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!session.canRedo)
            }
            CommandGroup(before: .toolbar) {
                Button("Pattern") { session.workspace = .pattern }
                    .keyboardShortcut("1")
                Button("Maschinen") { session.workspace = .machines }
                    .keyboardShortcut("2")
                Button("Song") { session.workspace = .song }
                    .keyboardShortcut("3")
                Divider()
            }
            CommandMenu("Transport") {
                Button(session.isPlaying ? "Stopp" : "Abspielen") { session.togglePlay() }
                    .keyboardShortcut(.return, modifiers: .command)
                Picker("Modus", selection: Binding(get: { session.playMode }, set: { session.setPlayMode($0) })) {
                    Text("Loop (Patterns wiederholen)").tag(PlayMode.loop)
                    Text("Song (Sequenz abspielen)").tag(PlayMode.song)
                }
                Button("Alle Spuren mutieren") { session.mutateAll(amount: 0.3) }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
    }
}

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
#endif
