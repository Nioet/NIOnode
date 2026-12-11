import MusikEngine
import SwiftUI

/// Einstellungen der ausgewählten Spur: Klang, Mix und Generatoren.
struct InspectorView: View {
    @Environment(Session.self) private var session
    @FocusState private var nameFocused: Bool
    @State private var euclidHits = 5
    @State private var euclidRotate = 0
    @State private var mutateAmount: Float = 0.35
    @State private var randomDensity: Float = 0.35

    private var track: Int { session.cursorTrack }

    var body: some View {
        let voice = session.voices[track]
        let length = session.patterns[track].length

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("GENERATOR · SPUR \(track + 1) · \(voice.generator.name.uppercased())")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.35, green: 0.55, blue: 0.85))
                    .help("Ein Generator erzeugt Klang und hat eine eigene Spur im Tracker")
                    .padding(.bottom, -10)
                // Kopf
                HStack {
                    TextField("Name", text: Binding(get: { voice.name },
                                                    set: { session.rename(track: track, $0) }))
                        .textFieldStyle(.plain)
                        .onSubmit { session.finishRename(track: track) }
                        .focused($nameFocused)
                        .onChange(of: nameFocused) { _, on in if !on { session.finishRename(track: track) } }
                        .onChange(of: track) { old, _ in session.finishRename(track: old) }
                        .font(.system(size: 16, weight: .semibold))
                    switch voice.generator {
                    case .fm:
                        PresetMenu(categories: VoicePreset.categories, kits: VoicePreset.kits) { session.applyPreset($0, track: track) }
                    case .bass:
                        PresetMenu(categories: BassPreset.categories, kits: BassPreset.kits) { session.applyBassPreset($0, track: track) }
                    case .speech:
                        PresetMenu(categories: SpeechPreset.categories) { session.applySpeechPreset($0, track: track) }
                            .help("Presets ändern nur die Wiedergabe – Text und Stimme bleiben")
                    case .poly:
                        PresetMenu(categories: PolyPreset.categories, kits: PolyPreset.kits) { session.applyPolyPreset($0, track: track) }
                    case .brass:
                        PresetMenu(categories: BrassPreset.categories, kits: BrassPreset.kits) { session.applyBrassPreset($0, track: track) }
                    default:
                        PresetMenu(categories: SynthPreset.categories(voice.generator),
                                   kits: SynthPreset.kits(voice.generator)) { session.applySynthPreset($0, track: track) }
                    }
                    MuteSoloButtons(track: track, large: true)
                    Button {
                        session.audition(track: track)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                    .help("Vorhören")
                }

                HStack {
                    Text("Länge").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(length) / 16tel").monospacedDigit()
                    Stepper("", value: Binding(get: { length }, set: { session.setLength(track: track, $0) }),
                            in: 1...maxRows)
                        .labelsHidden()
                }
                .font(.system(size: 11))

                HStack(spacing: 6) {
                    Text("Pattern").foregroundStyle(.secondary)
                    Text(session.editPatterns[track].patternName).font(Theme.mono)
                    Text("· \(session.banks[track].count) in der Bank").foregroundStyle(.secondary)
                    Spacer()
                    Button("Neu") { session.newPattern(track: track) }
                        .help("Neues leeres Pattern für diese Spur")
                    Button("Kopie") { session.duplicatePattern(track: track) }
                        .help("Aktuelles Pattern duplizieren – gut für Variationen")
                    Button {
                        session.deletePattern(track: track)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(session.banks[track].count <= 1)
                    .help("Pattern löschen")
                }
                .font(.system(size: 11))
                .controlSize(.small)

                GeneratorPicker(selected: voice.generator) { session.setGenerator(track: track, $0) }
                .help(Generator.allCases.map { "\($0.name): \($0.summary)" }.joined(separator: "\n"))

                StepEditBar(track: track)

                switch voice.generator {
                case .fm:
                    group("Klang", params: [.tune, .pitchEnv, .pitchDecay, .decay], lockable: true)
                    group("FM", params: [.fmRatio, .fmAmount, .fmDecay, .feedback], lockable: true)
                    group("Rauschen", params: [.noise, .noiseColor, .noiseDecay, .drive], lockable: true)
                    group("Klatschen & Metall", params: [.clap, .metal], lockable: true)
                    variationSection(voice)
                    group("Mix", params: [.level, .pan], lockable: true)
                case .slicer:
                    SlicerSection(track: track)
                    variationSection(voice)
                    group("Mix", params: [.level, .pan, .drive])
                case .bass:
                    BassSection(track: track)
                    variationSection(voice)
                    group("Mix", params: [.level, .pan, .drive])
                case .poly:
                    PolySection(track: track)
                    variationSection(voice)
                    group("Mix", params: [.level, .pan, .drive])
                case .brass:
                    BrassSection(track: track)
                    variationSection(voice)
                    group("Mix", params: [.level, .pan, .drive])
                case .speech:
                    SpeechSection(track: track)
                    variationSection(voice)
                    group("Mix", params: [.level, .pan, .drive])
                case let g:
                    SynthSection(track: track, generator: g)
                    variationSection(voice)
                    group("Mix", params: [.level, .pan, .drive])
                }
                ConnectionList(title: "Ausgänge", connections: session.graph.outputs(of: .track(track)),
                               connectFrom: .track(track))

                Divider()
                generators(length: length, evolve: voice.evolve)
            }
            .padding(14)
        }
        .background(Theme.panel)
    }

    /// `lockable`: Regler kann Schritt-Werte schreiben (nur Parameter, die der Generator selbst hat)
    private func group(_ title: String, params: [TrackParam], lockable: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle(text: title)
            ForEach(params) { p in
                let get = { session.voices[track][p] }
                let set = { (v: Float) in session.setParam(track: track, p, v) }
                let live = session.live.trackMod(track: track, space: .voice, param: p.rawValue)
                ParamSlider(label: p.label, format: { p.display($0) },
                            value: (lockable ? session.lockable(track: track, param: p.rawValue, get: get, set: set)
                                             : Binding(get: get, set: set)).showing(live),
                            defaultValue: p.defaultValue,
                            lock: lockable ? session.lockState(track: track, param: p.rawValue) : nil,
                            onClearLock: session.clearLockAction(track: track, param: p.rawValue),
                            live: live != nil, liveTint: Theme.lfo)
            }
        }
    }

    private func variationSection(_ voice: Voice) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle(text: "Lebendigkeit")
            ParamSlider(label: "Variation",
                        format: { $0 <= 0.001 ? "aus" : "\(Int(($0 * 100).rounded())) %" },
                        value: Binding(get: { session.voices[track].variation },
                                       set: { session.setVariation(track: track, $0) }),
                        defaultValue: 0)
                .help("Jeder Schlag weicht zufällig von den Klangwerten ab – nie zweimal gleich. Für Snares, die man nicht festnageln kann. Die Grundtonhöhe bleibt dabei fest.")
        }
    }

    private func generators(length: Int, evolve: Float) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Generieren")

            HStack(spacing: 6) {
                Text("Euklid").foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                Stepper("\(euclidHits) Schläge", value: $euclidHits, in: 0...maxRows)
                Stepper("↻\(euclidRotate)", value: $euclidRotate, in: -32...32)
                Spacer()
                Button("Setzen") {
                    session.euclid(track: track, hits: min(euclidHits, length), rotate: euclidRotate)
                }
            }
            .font(.system(size: 11))
            .monospacedDigit()

            HStack(spacing: 6) {
                ParamSlider(label: "Mutieren", format: { "\(Int($0 * 100)) %" },
                            value: $mutateAmount, labelWidth: 52, undoable: false)
                Button("Los") { session.mutate(track: track, amount: mutateAmount) }
            }

            HStack(spacing: 6) {
                ParamSlider(label: "Zufall", format: { "\(Int($0 * 100)) %" },
                            value: $randomDensity, labelWidth: 52, undoable: false)
                Button("Neu") { session.randomize(track: track, density: randomDensity) }
            }

            ParamSlider(label: "Evolve", format: { $0 == 0 ? "aus" : "\(Int($0 * 100)) %" },
                        value: Binding(get: { evolve }, set: { session.setEvolve(track: track, $0) }),
                        defaultValue: 0, labelWidth: 52)
                .help("Mutiert die Spur automatisch bei jedem neuen Takt, während sie läuft.")

            HStack {
                Button("Spur leeren", role: .destructive) { session.clear(track: track) }
                Spacer()
            }
            .font(.system(size: 11))
        }
    }
}

/// Klangquelle der Spur: Tasten mit Symbol, passen auch in eine schmale Seitenleiste
private struct GeneratorPicker: View {
    let selected: Generator
    let choose: (Generator) -> Void
    @State private var width: CGFloat = 400

    /// Knöpfe nie schmaler als das: Symbol und Name bleiben lesbar
    static let minButton: CGFloat = 66

    /// Spalten so wählen, dass die Zeilen gleichmäßig voll sind – keine Zeile mit nur einem Knopf
    static func columns(count n: Int, width: CGFloat) -> Int {
        let fit = max(2, Int((width + 3) / (minButton + 3)))
        let rows = Int((Double(n) / Double(fit)).rounded(.up))
        return Int((Double(n) / Double(rows)).rounded(.up))
    }

    var body: some View {
        let cols = Self.columns(count: Generator.allCases.count, width: width)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: cols), spacing: 3) {
            ForEach(Generator.allCases) { g in
                let on = g == selected
                Button {
                    if !on { choose(g) }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: g.symbol).font(.system(size: 13))
                            .frame(height: 15)
                        Text(g.name)
                            .font(.system(size: 10, weight: on ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .foregroundStyle(on ? Color.black : Color.primary)
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? Theme.accent : Color.white.opacity(0.07)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(g.summary)
            }
        }
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, w in width = w }
        })
    }
}

/// Preset-Menü mit Rubriken als Untermenüs – kurz und nach Instrument sortiert.
struct PresetMenu<P: NamedPreset>: View {
    let categories: [PresetCategory<P>]
    var kits: [PresetCategory<P>] = []
    let apply: (P) -> Void

    var body: some View {
        Menu("Preset") {
            ForEach(categories) { category in
                Menu(category.name) {
                    ForEach(category.presets) { preset in
                        Button(preset.name) { apply(preset) }
                    }
                }
            }
            if !kits.isEmpty {
                Divider()
                ForEach(kits) { kit in
                    Menu(kit.name) {
                        ForEach(kit.presets) { preset in
                            Button(preset.name) { apply(preset) }
                        }
                    }
                }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}
