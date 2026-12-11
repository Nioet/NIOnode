import MusikEngine
import SwiftUI

struct TransportBar: View {
    @Environment(Session.self) private var session
    @State private var savingProject = false
    @State private var openingProject = false
    @State private var exportingWAV = false
    @State private var wavDocument: WAVDocument?
    @State private var rendering = false
    @State private var message: String?

    var body: some View {
        @Bindable var session = session

        HStack(spacing: 18) {
            Button {
                session.togglePlay()
            } label: {
                Image(systemName: session.isPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 15))
                    .frame(width: 34, height: 26)
                    .background(session.isPlaying ? Theme.accent : Color.white.opacity(0.1))
                    .foregroundStyle(session.isPlaying ? Color.black : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .help("Abspielen/Stopp (Leertaste im Raster, ⌘↩)")

            Picker("Ansicht", selection: $session.workspace) {
                ForEach(Workspace.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            .help("Pattern (⌘1) · Maschinen (⌘2) · Song (⌘3)")

            Picker("Modus", selection: Binding(get: { session.playMode }, set: { session.setPlayMode($0) })) {
                ForEach(PlayMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 110)
            .help("Loop: jede Spur wiederholt ihr Pattern · Song: die Sequenz bestimmt den Ablauf")

            HStack(spacing: 4) {
                Text("BPM").foregroundStyle(.secondary)
                TextField("BPM", value: Binding(get: { Double(session.bpm) },
                                                set: { session.setBPM(Float($0)) }),
                          format: .number.precision(.fractionLength(0...1)))
                    .frame(width: 48)
                    .multilineTextAlignment(.trailing)
                Stepper("", value: Binding(get: { Double(session.bpm) }, set: { session.setBPM(Float($0)) }),
                        in: 20...400, step: 1)
                    .labelsHidden()
            }
            .fixedSize()

            ParamSlider(label: "Swing", format: { "\(Int($0 * 100)) %" },
                        value: Binding(get: { session.swing }, set: { session.setSwing($0) }),
                        defaultValue: 0, labelWidth: 36)
                .frame(width: 160)

            Button {
                session.mutateAll(amount: 0.3)
            } label: {
                Image(systemName: "dice")
            }
            .help("Alle Spuren leicht mutieren (⇧⌘M)")

            GlobalMuteSolo()

            Spacer()

            if rendering {
                ProgressView().controlSize(.small)
            }
            if let message {
                Text(message).foregroundStyle(.secondary).lineLimit(1)
            }

            Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!session.canUndo).help("Rückgängig (⌘Z)")
            Button { session.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!session.canRedo).help("Wiederholen (⇧⌘Z)")

            #if os(macOS)
            Button { ProjectFiles.open(session) } label: { Image(systemName: "folder") }
                .help("Projekt öffnen (⌘O)")
            Button { ProjectFiles.save(session) } label: { Image(systemName: "square.and.arrow.down") }
                .help(session.documentURL.map { "Sichern in „\($0.lastPathComponent)“ (⌘S)" } ?? "Projekt sichern (⌘S)")
            #else
            Button { openingProject = true } label: { Image(systemName: "folder") }
                .help("Projekt öffnen")
                .fileImporter(isPresented: $openingProject, allowedContentTypes: [.json]) { result in
                    openProject(result)
                }

            Button { savingProject = true } label: { Image(systemName: "square.and.arrow.down") }
                .help("Projekt sichern")
                .fileExporter(isPresented: $savingProject, document: ProjectDocument(project: session.project),
                              contentType: .json, defaultFilename: "Projekt") { result in
                    if case .failure(let error) = result { message = error.localizedDescription }
                }

            #endif

            Menu {
                ForEach([4, 8, 16, 32], id: \.self) { bars in
                    Button("\(bars) Takte") { renderWAV(bars: bars) }
                }
                Divider()
                Button("Song: Takt \(session.song.loopStart + 1)–\(session.song.loopEnd)") { renderWAV(bars: 0, song: true) }
            } label: {
                Label("WAV", systemImage: "waveform")
            }
            .fixedSize()
            .disabled(rendering)
            .fileExporter(isPresented: $exportingWAV, document: wavDocument, contentType: .wav,
                          defaultFilename: "NIOnode") { result in
                if case .failure(let error) = result { message = error.localizedDescription }
                wavDocument = nil
            }

            PeakMeter()
        }
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.panel)
    }

    private func openProject(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                session.load(try Project.load(from: url))
                message = "\(url.lastPathComponent) geladen"
            } catch {
                message = "Konnte nicht laden: \(error.localizedDescription)"
            }
        case .failure(let error):
            message = error.localizedDescription
        }
    }

    private func renderWAV(bars: Int, song: Bool = false) {
        rendering = true
        message = nil
        Task {
            defer { rendering = false }
            do {
                let url = try await session.renderWAV(bars: bars, song: song)
                wavDocument = WAVDocument(data: try Data(contentsOf: url))
                try? FileManager.default.removeItem(at: url)
                exportingWAV = true
            } catch {
                message = "Export fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }
}
