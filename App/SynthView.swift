import MusikEngine
import SwiftUI
import UniformTypeIdentifiers

/// Inspector für Wavetable, Physik, Granular, Sampler, Drone und Chip: Klaviatur, ggf. Sample, Regler nach Gruppen.
struct SynthSection: View {
    @Environment(Session.self) private var session
    let track: Int
    let generator: Generator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    SectionTitle(text: "Klaviatur")
                    Spacer()
                    Stepper("Oktave \(session.editOctave)", value: Binding(
                        get: { session.editOctave }, set: { session.editOctave = $0 }), in: 0...6)
                        .font(.system(size: 11))
                        .monospacedDigit()
                }
                MiniKeyboard(track: track)
                Text(hint)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if generator.usesSample { SampleBox(track: track, generator: generator) }
            if generator == .robo { RoboTextBox(track: track).id(track) }
            ForEach(generator.synthGroups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 5) {
                    SectionTitle(text: group)
                    ForEach(generator.synthParams.filter { $0.group == group }) { p in
                        if p.isChord {
                            ChordPicker(track: track, param: p.index,
                                        get: { $0.voices[track][p] },
                                        set: { $0.setSynthParam(track: track, p, $1) })
                        } else {
                            SynthControl(track: track, param: p)
                        }
                    }
                }
            }
        }
    }

    private var hint: String {
        switch generator {
        case .wave: "„Stelle“ ist das Herz: langsam drehen oder per LFO bewegen, dann morpht der Klang durch die Tabelle."
        case .phys: "Klingt von selbst aus wie ein echtes Instrument. „Streichen“ hält den Ton, solange die Note hält."
        case .grain: "Ohne geladenes Sample nimmt „Quelle“ einen eingebauten Klang. Lange Notenlänge + Wandern = Wolke."
        case .sampler: "C-3 spielt das Sample in Originalhöhe. Ohne Sample spielt eine eingebaute Quelle."
        case .drone: "Lange Noten: Notenlänge „halten“. Ganz links Rauschen durch Resonatoren, rechts reine Teiltöne."
        case .chip: "Arpeggio macht aus einer Note einen Akkord. Rauschen + kurze Notenlänge = Chip-Drums."
        case .robo: "Jede Note spricht – „Silbe“ lässt den Computer singen: eine Note je Silbe, der Vokal hält so lange wie die Note."
        case .strings: "Instrument wählt den Korpus, Oktave und Noten die Lage. Lange Flächen: Notenlänge „halten“, Attack lang."
        default: ""
        }
    }
}

/// Sample laden (für Granular und Sampler – gleiches Sample wie beim Slicer)
private struct SampleBox: View {
    @Environment(Session.self) private var session
    let track: Int
    let generator: Generator
    @State private var importing = false
    @State private var loading = false
    @State private var error: String?
    @State private var targeted = false

    var body: some View {
        let voice = session.voices[track]
        let usesBuiltin = generator.synthParam("source").map { Int($0.mapped(voice[$0])) != 0 } ?? false
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionTitle(text: "Sample")
                Spacer()
                if loading { ProgressView().controlSize(.mini) }
                Button("Laden …") { importing = true }.controlSize(.small)
                if voice.sample != nil {
                    Button { session.setSample(track: track, nil) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .help("Sample entfernen")
                }
            }
            Text(voice.sample.map { "\($0.name) · \(String(format: "%.2f s", $0.duration))" }
                 ?? "Kein Sample – Datei hierher ziehen oder laden")
                .font(.system(size: 10))
                .foregroundStyle(voice.sample == nil ? .secondary : .primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(targeted ? 0.15 : 0.06)))
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    load(url)
                    return true
                } isTargeted: { targeted = $0 }
            if usesBuiltin && voice.sample != nil {
                Text("„Quelle“ steht auf einem eingebauten Klang – für das Sample auf „Sample“ stellen.")
                    .font(.system(size: 10)).foregroundStyle(.orange)
            }
            if let error { Text(error).font(.system(size: 10)).foregroundStyle(.red) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { load(url) }
        }
    }

    private func load(_ url: URL) {
        loading = true
        error = nil
        Task {
            defer { loading = false }
            do {
                try await session.loadSample(track: track, from: url)
                // Sample geladen: Quelle auf „Sample“ stellen
                if let source = generator.synthParam("source") {
                    session.setSynthParam(track: track, source, source.normalized(0))
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct SynthControl: View {
    @Environment(Session.self) private var session
    let track: Int
    let param: SynthParam

    var body: some View {
        let binding = session.lockable(track: track, param: param.index,
                                       get: { session.voices[track][param] },
                                       set: { session.setSynthParam(track: track, param, $0) })
        let value = binding.wrappedValue
        Group {
            if let steps = param.steps {
                HStack(spacing: 8) {
                    Text(param.label)
                        .foregroundStyle(.secondary)
                        .frame(width: 88, alignment: .leading)
                    StepButtons(count: steps, selected: min(steps - 1, Int(value * Float(steps))),
                                title: { param.display((Float($0) + 0.5) / Float(steps)) },
                                choose: {
                            session.checkpoint()
                            binding.wrappedValue = (Float($0) + 0.5) / Float(steps)
                            if !session.isPlaying { session.audition(track: track) }
                        })
                }
                .font(.system(size: 11))
            } else if let space = param.generator.synthSpace {
                let live = session.live.trackMod(track: track, space: space, param: param.index)
                ParamSlider(label: param.label, format: { param.display($0) }, value: binding.showing(live),
                            defaultValue: param.defaultValue,
                            lock: session.lockState(track: track, param: param.index),
                            onClearLock: session.clearLockAction(track: track, param: param.index),
                            live: live != nil, liveTint: Theme.lfo)
            }
        }
        .help(param.help)
    }
}

/// Sprachcomputer: Text eingeben, die erkannten Laute sehen, anhören
private struct RoboTextBox: View {
    @Environment(Session.self) private var session
    let track: Int
    @State private var draft = ""
    @State private var commit: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                SectionTitle(text: "Was gesagt wird")
                Spacer()
                Button {
                    session.audition(track: track, velocity: 0xC0, pitch: 0)
                } label: {
                    Label("Anhören", systemImage: "play.fill")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .help("Spricht den Text einmal mit den aktuellen Reglern")
            }
            TextEditor(text: $draft)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(minHeight: 46, maxHeight: 100)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.3)))
                .help("Deutscher Text. Satzzeichen machen Pausen, „?“ hebt die Stimme. Zahlen werden ausgesprochen.")
                .onChange(of: draft) { _, text in
                    commit?.cancel()
                    commit = Task {
                        try? await Task.sleep(for: .milliseconds(350))  // nach kurzer Tipp-Pause übernehmen
                        guard !Task.isCancelled else { return }
                        session.setRoboText(track: track, text)
                    }
                }
            Text(verbatim: Phonemizer.display(Phonemizer.phonemes(draft)))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .help("So zerlegt der Computer den Text in Laute (GROSS = betont, ː = lang)")
        }
        .onAppear { draft = session.voices[track].robo ?? Phonemizer.defaultText }
        .onChange(of: session.voices[track].robo) { _, text in
            let t = text ?? Phonemizer.defaultText
            if t != draft { draft = t }  // Preset oder Rückgängig
        }
    }
}
