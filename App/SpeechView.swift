import MusikEngine
import SwiftUI

/// Sprach-Generator im Inspector: was gesagt wird (Text, Stimme, Ausdruck), die Aufnahme mit Wörtern
/// und die Wiedergabe-Regler.
struct SpeechSection: View {
    @Environment(Session.self) private var session
    let track: Int
    @State private var voices: [SpeechVoiceInfo] = []

    private var clip: SpeechClip { session.voices[track].speechClip ?? SpeechClip() }

    var body: some View {
        let settings = clip.settings
        VStack(alignment: .leading, spacing: 12) {
            textSection(settings)
            voiceSection(settings)
            recording
            ForEach(SpeechParam.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 5) {
                    SectionTitle(text: group.rawValue)
                    ForEach(SpeechParam.allCases.filter { $0.group == group }) { p in
                        SpeechControl(track: track, param: p)
                    }
                }
            }
        }
        .onAppear { if voices.isEmpty { voices = SpeechVoices.all } }
        // Nach einer kurzen Tipp-Pause neu sprechen
        .task(id: settings) {
            guard clip.isOutdated else { return }
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            await session.speak(track: track)
        }
    }

    private func update(_ change: (inout SpeechSettings) -> Void, undoable: Bool = true) {
        var s = clip.settings
        change(&s)
        session.setSpeechSettings(track: track, s, undoable: undoable)
    }

    // MARK: Text

    private func textSection(_ settings: SpeechSettings) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                SectionTitle(text: "Was gesagt wird")
                Spacer()
                status
            }
            TextEditor(text: Binding(get: { clip.settings.text },
                                     set: { t in update({ $0.text = t }, undoable: false) }))
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(minHeight: 58, maxHeight: 110)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.3)))
                .help("Was die Stimme sagt. Nach einer kurzen Tipp-Pause wird neu gesprochen.")
            Text(verbatim: "*betont*  ·  | kurze Pause  ·  {ABC} buchstabieren")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .help("*Wort* = betont, | = Pause, {NIO} = Buchstabe für Buchstabe")
        }
    }

    @ViewBuilder private var status: some View {
        if session.speechRendering.contains(track) {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("spricht …").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        } else if let error = session.speechErrors[track] {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.orange)
                .lineLimit(2)
        } else if clip.isOutdated {
            Button("Sprechen") { Task { await session.speak(track: track) } }
                .controlSize(.small)
        }
    }

    // MARK: Stimme & Ausdruck

    private func voiceSection(_ settings: SpeechSettings) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle(text: "Stimme")
            HStack(spacing: 8) {
                Text("Stimme").foregroundStyle(.secondary).frame(width: 88, alignment: .leading)
                Menu {
                    voiceMenu(selected: settings.voiceID)
                } label: {
                    Text(voiceLabel(settings.voiceID)).lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .help("Systemstimmen dieses Geräts. Mehr (auch Premium-Qualität): Systemeinstellungen → Bedienungshilfen → Gesprochene Inhalte → Systemstimme → Stimmen verwalten")
            }
            .font(.system(size: 11))
            ParamSlider(label: "Sprechtempo",
                        format: { u in String(format: "%.2f×", Self.rate(u)) },
                        value: Binding(get: { Self.rateU(clip.settings.rate) },
                                       set: { u in update({ $0.rate = Self.rate(u) }, undoable: false) }),
                        defaultValue: Self.rateU(1))
                .help("Wie schnell die Stimme spricht – wird neu gesprochen (anders als „Tempo“ unten, das die Aufnahme dehnt)")
            ParamSlider(label: "Stimmlage",
                        format: { u in
                            let p = Int(Self.pitch(u).rounded())
                            return p == 0 ? "normal" : "\(p > 0 ? "+" : "")\(p) %"
                        },
                        value: Binding(get: { (clip.settings.pitch + 50) / 150 },
                                       set: { u in update({ $0.pitch = Self.pitch(u) }, undoable: false) }),
                        defaultValue: 50.0 / 150)
                .help("Höhere oder tiefere Sprechstimme mit natürlicher Satzmelodie – wird neu gesprochen")
            Toggle("Wort für Wort sprechen", isOn: Binding(get: { clip.settings.wordByWord },
                                                           set: { v in update { $0.wordByWord = v } }))
                .font(.system(size: 11))
                #if os(macOS)
                .toggleStyle(.checkbox)
                #endif
                .help("Jedes Wort einzeln aufnehmen: saubere Schnitte zum Zerhacken, aber ohne Satzmelodie – roboterhaft")
        }
    }

    private static func rate(_ u: Float) -> Float { 0.4 * pow(5, u) }
    private static func rateU(_ r: Float) -> Float { log(r / 0.4) / log(5) }
    private static func pitch(_ u: Float) -> Float { u * 150 - 50 }

    private func voiceLabel(_ id: String) -> String {
        guard let v = voices.first(where: { $0.id == id }) else { return "Nicht installiert" }
        return v.qualityName.isEmpty ? v.name : "\(v.name) · \(v.qualityName)"
    }

    @ViewBuilder private func voiceMenu(selected: String) -> some View {
        let groups: [(String, [SpeechVoiceInfo])] = [
            ("Deutsch", voices.filter { $0.language.hasPrefix("de") && !$0.isNovelty && !$0.isPersonal }),
            ("Eigene Stimme", voices.filter(\.isPersonal)),
            ("English", voices.filter { $0.language.hasPrefix("en") && !$0.isNovelty && !$0.isPersonal }),
            ("Effektstimmen (englisch)", voices.filter(\.isNovelty)),
            ("Andere Sprachen", voices.filter {
                !$0.language.hasPrefix("de") && !$0.language.hasPrefix("en") && !$0.isNovelty && !$0.isPersonal
            }),
        ]
        ForEach(groups, id: \.0) { title, list in
            if !list.isEmpty {
                if title == "Andere Sprachen" {
                    Menu(title) { voiceButtons(list, selected: selected, showLanguage: true) }
                } else {
                    Section(title) { voiceButtons(list, selected: selected, showLanguage: title != "Deutsch") }
                }
            }
        }
        Divider()
        Button("Eigene Stimme freigeben …") {
            Task {
                _ = await SpeechVoices.requestPersonalVoice()
                voices = SpeechVoices.all
            }
        }
        .help("Personal Voice: in den Systemeinstellungen mit der eigenen Stimme angelegt, hier nach Erlaubnis nutzbar")
        Button("Liste aktualisieren") { voices = SpeechVoices.all }
    }

    private func voiceButtons(_ list: [SpeechVoiceInfo], selected: String, showLanguage: Bool) -> some View {
        ForEach(list) { v in
            Button {
                update { $0.voiceID = v.id }
            } label: {
                let quality = v.qualityName.isEmpty ? "" : " · \(v.qualityName)"
                let lang = showLanguage ? " (\(v.languageName))" : ""
                if v.id == selected {
                    Label(v.name + quality + lang, systemImage: "checkmark")
                } else {
                    Text(v.name + quality + lang)
                }
            }
        }
    }

    // MARK: Aufnahme

    private var recording: some View {
        let words = clip.words
        let mode = Int(SpeechParam.mode.mapped(session.voices[track][SpeechParam.mode]))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(text: "Wörter")
                Spacer()
                if let audio = clip.audio {
                    Text(Format.seconds(Float(audio.duration)))
                        .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            SpeechWaveform(track: track, clip: clip)
            if !words.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 4)], alignment: .leading, spacing: 4) {
                    ForEach(words.indices, id: \.self) { i in
                        WordChip(track: track, index: i, text: words[i].text, showNote: mode == 2,
                                 playing: session.live.slices[track] == i)
                    }
                }
                Text(mode == 2
                     ? "Wort per Note: C-2 spielt das 1. Wort, C#2 das 2. … Klick auf ein Wort spielt es."
                     : "Klick auf ein Wort spielt es. Unter „Noten spielen“ wählen, ob eine Note den Satz oder ein Wort spricht.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Wellenform der Aufnahme mit Wortgrenzen; das gerade gespielte Wort leuchtet.
private struct SpeechWaveform: View {
    @Environment(Session.self) private var session
    let track: Int
    let clip: SpeechClip

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35))
            if let audio = clip.audio, audio.frames > 0 {
                let overview = SpeechOverviewCache.overview(for: audio)
                let starts = clip.words.map { CGFloat($0.start) / CGFloat(audio.frames) }
                GeometryReader { geo in
                    canvas(overview: overview, starts: starts, playing: session.live.slices[track])
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { tap in
                            let x = tap.location.x / max(1, geo.size.width)
                            if let w = starts.lastIndex(where: { $0 <= x }) ?? (starts.isEmpty ? nil : 0) {
                                session.auditionWord(track: track, w)
                            }
                        })
                }
            } else {
                Text(session.speechRendering.contains(track) ? "spricht …" : "Noch nichts gesprochen")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 70)
        .opacity(clip.isOutdated && clip.audio != nil ? 0.55 : 1)
    }

    private func canvas(overview: [Float], starts: [CGFloat], playing: Int) -> some View {
        Canvas { ctx, size in
            if playing >= 0 && playing < starts.count {
                let a = starts[playing] * size.width
                let b = (playing + 1 < starts.count ? starts[playing + 1] : 1) * size.width
                ctx.fill(Path(CGRect(x: a, y: 0, width: b - a, height: size.height)), with: .color(Theme.speech.opacity(0.28)))
            }
            let mid = size.height / 2
            if !overview.isEmpty {
                var path = Path()
                let barW = size.width / CGFloat(overview.count)
                for (i, v) in overview.enumerated() {
                    let h = max(0.5, CGFloat(v) * (mid - 3))
                    path.addRect(CGRect(x: CGFloat(i) * barW, y: mid - h, width: max(1, barW - 0.3), height: h * 2))
                }
                ctx.fill(path, with: .color(Theme.speech.opacity(0.8)))
            }
            for (i, s) in starts.enumerated() {
                let x = s * size.width
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.25)))
                ctx.draw(Text(String(format: "%02X", i)).font(.system(size: 8, design: .monospaced))
                            .foregroundColor(.white.opacity(0.55)),
                         at: CGPoint(x: x + 2, y: 2), anchor: .topLeading)
            }
        }
    }
}

private struct WordChip: View {
    @Environment(Session.self) private var session
    let track: Int
    let index: Int
    let text: String
    let showNote: Bool
    let playing: Bool

    var body: some View {
        Button {
            session.auditionWord(track: track, index)
        } label: {
            HStack(spacing: 4) {
                Text(showNote ? Note.name(pitch: index) : String(format: "%02X", index))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(playing ? Color.black.opacity(0.6) : Color.secondary)
                Text(text)
                    .font(.system(size: 11, weight: playing ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            .foregroundStyle(playing ? Color.black : Color.primary)
            .background(RoundedRectangle(cornerRadius: 4).fill(playing ? Theme.speech : Color.white.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(showNote ? "\(Note.name(pitch: index)) spielt „\(text)“" : "„\(text)“ anhören")
    }
}

private struct SpeechControl: View {
    @Environment(Session.self) private var session
    static let space: ModSpace = .speech
    let track: Int
    let param: SpeechParam

    var body: some View {
        let get = { session.voices[track][param] }
        let set = { (v: Float) in session.setSpeechParam(track: track, param, v) }
        let binding = session.lockable(track: track, param: param.rawValue, get: get, set: set)
        Group {
            if let steps = param.steps {
                HStack(spacing: 8) {
                    Text(param.label)
                        .foregroundStyle(.secondary)
                        .frame(width: 88, alignment: .leading)
                    Picker(param.label, selection: Binding<Int>(
                        get: { min(steps - 1, Int(binding.wrappedValue * Float(steps))) },
                        set: { session.checkpoint(); binding.wrappedValue = SpeechParam.modeValue($0) }
                    )) {
                        ForEach(0..<steps, id: \.self) { i in
                            Text(SpeechParam.modeNames[i]).tag(i)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
                .font(.system(size: 11))
            } else {
                let live = session.live.trackMod(track: track, space: Self.space, param: param.rawValue)
                ParamSlider(label: param.label, format: { param.display($0) }, value: binding.showing(live),
                            defaultValue: param.defaultValue,
                            lock: session.lockState(track: track, param: param.rawValue),
                            onClearLock: session.clearLockAction(track: track, param: param.rawValue),
                            live: live != nil, liveTint: Theme.lfo)
            }
        }
        .help(param.help)
    }
}

@MainActor
private enum SpeechOverviewCache {
    static var cache: [UUID: [Float]] = [:]

    static func overview(for sample: Sample) -> [Float] {
        if let hit = cache[sample.id] { return hit }
        if cache.count > 16 { cache.removeAll() }
        let o = sample.overview(buckets: 320)
        cache[sample.id] = o
        return o
    }
}
