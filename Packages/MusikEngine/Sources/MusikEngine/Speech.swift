import AVFoundation
import DSPCore
import Foundation

// MARK: - Regler des Sprach-Generators

/// Wiedergabe-Regler des Sprach-Generators (normiert 0…1, Abbildung im C++-Kern).
/// Sie wirken sofort; was gesagt wird und von welcher Stimme, steht in `SpeechSettings`.
public enum SpeechParam: Int, CaseIterable, Sendable, Identifiable {
    case mode, tune, speed, grain, scatter, start, reverse, length, attack, release

    public var id: Int { rawValue }

    public enum Group: String, CaseIterable, Sendable {
        case play = "Wiedergabe"
        case grains = "Körner"
        case envelope = "Lautstärke"
    }

    public var group: Group {
        switch self {
        case .mode, .tune, .speed, .start, .reverse, .length: .play
        case .grain, .scatter: .grains
        case .attack, .release: .envelope
        }
    }

    public static let modeNames = ["Satz", "Der Reihe nach", "Wort per Note", "Zufall"]

    public var label: String {
        switch self {
        case .mode: "Noten spielen"
        case .tune: "Tonhöhe"
        case .speed: "Tempo"
        case .grain: "Korngröße"
        case .scatter: "Streuung"
        case .start: "Startpunkt"
        case .reverse: "Rückwärts"
        case .length: "Länge"
        case .attack: "Attack"
        case .release: "Release"
        }
    }

    public var help: String {
        switch self {
        case .mode: "Satz: jede Note spricht den ganzen Text. Der Reihe nach: jede Note das nächste Wort. Wort per Note: C-2 = 1. Wort, C#2 = 2. Wort … Zufall: ein zufälliges Wort"
        case .tune: "Transponiert die Stimme in Halbtönen, ohne das Tempo zu ändern (dazu kommt die Note)"
        case .speed: "Dehnt oder staucht die Sprache, ohne die Tonhöhe zu ändern"
        case .grain: "Größe der Klangkörner beim Dehnen/Transponieren – klein (unter 15 ms) = summender Roboter"
        case .scatter: "Körner zufällig aus der Umgebung holen – verschmiert, wolkig"
        case .start: "Wo im Satz bzw. Wort die Wiedergabe beginnt"
        case .reverse: "Wahrscheinlichkeit, dass eine Note rückwärts spricht"
        case .length: "Wie lange eine Note spricht, in 16teln – ganz links: bis zum Ende des Worts/Satzes"
        case .attack: "Einblenden am Anfang jeder Note"
        case .release: "Ausblenden am Ende"
        }
    }

    public var defaultValue: Float { mk_speech_param_default(Int32(rawValue)) }
    public static var defaults: [Float] { allCases.map(\.defaultValue) }
    public func mapped(_ u: Float) -> Float { mk_map_speech_param(Int32(rawValue), u) }
    public var steps: Int? { self == .mode ? Int(MK_SPEECH_MODE_COUNT) : nil }

    public func display(_ u: Float) -> String {
        let v = mapped(u)
        switch self {
        case .mode: return Self.modeNames[min(Self.modeNames.count - 1, Int(v))]
        case .tune: return v == 0 ? "0 HT" : String(format: "%+.0f HT", v)
        case .speed: return abs(v - 1) < 0.01 ? "Original" : String(format: "%.2f×", v)
        case .grain: return String(format: "%.0f ms", v * 1000)
        case .scatter: return v < 0.001 ? "aus" : Format.seconds(v)
        case .start: return v < 0.005 ? "Anfang" : Format.percent(v / 0.95)
        case .reverse: return u < 0.01 ? "nie" : Format.percent(u)
        case .length: return v <= 0 ? "bis Ende" : Format.noteName(rows: v)
        case .attack, .release: return Format.seconds(v)
        }
    }

    /// Normierter Wert für einen Modus (Mitte der Stufe)
    public static func modeValue(_ index: Int) -> Float { (Float(index) + 0.5) / Float(MK_SPEECH_MODE_COUNT) }
}

// MARK: - Was gesagt wird

/// Was gesagt wird und wie: Text, Stimme und Ausdruck. Ändert sich etwas davon, muss neu gesprochen werden.
public struct SpeechSettings: Codable, Equatable, Hashable, Sendable {
    /// Text mit Auszeichnung: *betont*, | Pause, {ABC} buchstabieren
    public var text: String
    public var voiceID: String
    /// Sprechtempo 0.4…2 (1 = normal)
    public var rate: Float
    /// Stimmlage −50…+100 % (0 = normal)
    public var pitch: Float
    /// Jedes Wort einzeln sprechen: saubere Schnitte, aber ohne Satzmelodie
    public var wordByWord: Bool

    public init(text: String = "Hallo, ich bin NIOnode.", voiceID: String = SpeechVoices.defaultVoiceID,
                rate: Float = 1, pitch: Float = 0, wordByWord: Bool = false) {
        self.text = text
        self.voiceID = voiceID
        self.rate = rate.clamped(to: 0.4...2)
        self.pitch = pitch.clamped(to: -50...100)
        self.wordByWord = wordByWord
    }
}

/// Ein Wort in der Aufnahme
public struct SpeechWord: Codable, Equatable, Hashable, Sendable {
    public var start: Int  // Frame
    public var text: String

    public init(start: Int, text: String) {
        self.start = start
        self.text = text
    }
}

/// Text + gerenderte Aufnahme. Die Aufnahme reist mit dem Projekt (auch aufs iPhone, wo die Stimme fehlen kann).
public struct SpeechClip: Codable, Equatable, Sendable {
    public var settings: SpeechSettings
    /// Zuletzt gesprochene Fassung (nil = noch nicht gesprochen)
    public var audio: Sample?
    public var spoken: SpeechSettings?
    public var words: [SpeechWord]

    public init(settings: SpeechSettings = SpeechSettings(), audio: Sample? = nil, spoken: SpeechSettings? = nil,
                words: [SpeechWord] = []) {
        self.settings = settings
        self.audio = audio
        self.spoken = spoken
        self.words = words
    }

    /// Text/Stimme/Ausdruck geändert, aber noch nicht neu gesprochen
    public var isOutdated: Bool { audio == nil || spoken != settings }
}

// MARK: - Stimmen

public struct SpeechVoiceInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let language: String
    public let quality: Int        // 1 Standard, 2 Erweitert, 3 Premium
    public let isNovelty: Bool     // Effekt-Stimmen (Zarvox, Whisper …)
    public let isPersonal: Bool    // eigene Stimme (Personal Voice)

    public var qualityName: String {
        switch quality {
        case 3: "Premium"
        case 2: "Erweitert"
        default: ""
        }
    }

    public var languageName: String {
        Locale(identifier: "de_DE").localizedString(forIdentifier: language) ?? language
    }
}

public enum SpeechVoices {
    public static var all: [SpeechVoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices().map { v in
            SpeechVoiceInfo(id: v.identifier, name: v.name, language: v.language, quality: v.quality.rawValue,
                            isNovelty: v.voiceTraits.contains(.isNoveltyVoice),
                            isPersonal: v.voiceTraits.contains(.isPersonalVoice))
        }
        .sorted { ($0.quality, $1.name) > ($1.quality, $0.name) }
    }

    /// Beste deutsche Stimme (Premium vor Erweitert vor Standard), sonst Systemsprache
    public static var defaultVoiceID: String {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let german = voices.filter { $0.language.hasPrefix("de") && !$0.voiceTraits.contains(.isNoveltyVoice) }
        if let best = german.max(by: { a, b in
            (a.quality.rawValue, a.name == "Anna" ? 1 : 0) < (b.quality.rawValue, b.name == "Anna" ? 1 : 0)
        }) { return best.identifier }
        return AVSpeechSynthesisVoice(language: nil)?.identifier ?? voices.first?.identifier ?? ""
    }

    public static func info(_ id: String) -> SpeechVoiceInfo? { all.first { $0.id == id } }

    /// Eigene Stimme (Personal Voice) freigeben lassen – macOS 14 / iOS 17
    public static func requestPersonalVoice() async -> Bool {
        await withCheckedContinuation { cont in
            AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }
}

// MARK: - Auszeichnung → SSML

public enum SpeechMarkup {
    /// Wörter des Textes (ohne Auszeichnung), z. B. für „Wort für Wort“
    public static func words(_ text: String) -> [String] {
        tokens(text).compactMap { if case .word(let w, _, _) = $0 { return w }; return nil }
    }

    enum Token: Equatable {
        case word(String, emphasis: Bool, spell: Bool)
        case pause
    }

    static func tokens(_ text: String) -> [Token] {
        var out: [Token] = []
        var emphasis = false, spell = false
        var current = ""
        func flush() {
            let w = current.trimmingCharacters(in: .whitespaces)
            if !w.isEmpty { out.append(.word(w, emphasis: emphasis, spell: spell)) }
            current = ""
        }
        for ch in text {
            switch ch {
            case "*": flush(); emphasis.toggle()
            case "{": flush(); spell = true
            case "}": flush(); spell = false
            case "|": flush(); out.append(.pause)
            case " ", "\n", "\t": flush()
            default: current.append(ch)
            }
        }
        flush()
        return out
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func ssml(_ tokens: [Token], rate: Float, pitch: Float) -> String {
        var body = ""
        for t in tokens {
            switch t {
            case .pause: body += "<break time=\"400ms\"/> "
            case .word(let w, let emphasis, let spell):
                var x = escape(w)
                // klein: sonst sagen deutsche Stimmen „großes I, großes D …“
                if spell { x = "<say-as interpret-as=\"characters\">\(x.lowercased())</say-as>" }
                if emphasis { x = "<emphasis level=\"strong\">\(x)</emphasis>" }
                body += x + " "
            }
        }
        let r = Int((rate * 100).rounded()), p = Int(pitch.rounded())
        return "<speak><prosody rate=\"\(r)%\" pitch=\"\(p >= 0 ? "+" : "")\(p)%\">\(body)</prosody></speak>"
    }
}

// MARK: - Sprechen (Text → Aufnahme mit Wortmarken)

public enum SpeechError: LocalizedError {
    case noVoice, empty, silent

    public var errorDescription: String? {
        switch self {
        case .noVoice: "Diese Stimme ist auf dem Gerät nicht installiert."
        case .empty: "Kein Text zum Sprechen."
        case .silent: "Die Stimme hat nichts gesprochen."
        }
    }
}

@MainActor
public final class SpeechRenderer {
    public static let shared = SpeechRenderer()
    private var busy: [AVSpeechSynthesizer] = []  // bis zum Ende festhalten

    public init() {}

    public struct Result: Sendable {
        public var sample: Sample
        public var words: [SpeechWord]
    }

    public func render(_ s: SpeechSettings) async throws -> Result {
        guard let voice = AVSpeechSynthesisVoice(identifier: s.voiceID) else { throw SpeechError.noVoice }
        let tokens = SpeechMarkup.tokens(s.text)
        guard tokens.contains(where: { if case .word = $0 { return true }; return false }) else { throw SpeechError.empty }

        var samples: [Float] = []
        var words: [SpeechWord] = []
        var sampleRate = 22050.0
        if s.wordByWord {
            // Jedes Wort für sich: saubere Grenzen, wie einzeln aufgenommen
            for t in tokens {
                switch t {
                case .pause:
                    samples += [Float](repeating: 0, count: Int(sampleRate * 0.3))
                case .word(let w, _, _):
                    let part = try await speak(SpeechMarkup.ssml([t], rate: s.rate, pitch: s.pitch), voice: voice)
                    sampleRate = part.sampleRate
                    let trimmed = Self.trim(part.samples, sampleRate: part.sampleRate)
                    guard !trimmed.isEmpty else { continue }
                    words.append(SpeechWord(start: samples.count, text: w))
                    samples += trimmed
                    samples += [Float](repeating: 0, count: Int(sampleRate * 0.04))
                }
                if Double(samples.count) > Sample.maxSeconds * sampleRate { break }
            }
        } else {
            let ssml = SpeechMarkup.ssml(tokens, rate: s.rate, pitch: s.pitch)
            let part = try await speak(ssml, voice: voice)
            sampleRate = part.sampleRate
            samples = part.samples
            words = part.marks.map { SpeechWord(start: $0.frame, text: $0.text) }
            // Stille am Anfang abschneiden, Wortanfänge mitziehen
            let lead = Self.firstSound(samples, sampleRate: sampleRate)
            if lead > 0 {
                samples.removeFirst(lead)
                words = words.map { SpeechWord(start: max(0, $0.start - lead), text: $0.text) }
            }
            if let end = Self.lastSound(samples, sampleRate: sampleRate) { samples.removeLast(samples.count - end) }
            if words.isEmpty { words = Self.splitBySilence(samples, sampleRate: sampleRate, names: SpeechMarkup.words(s.text)) }
            // Wortnamen so, wie sie getippt wurden (die Marken zeigen auf das SSML)
            let names = SpeechMarkup.words(s.text)
            if words.count == names.count {
                words = zip(words, names).map { w, name in
                    let clean = name.trimmingCharacters(in: .punctuationCharacters)
                    return SpeechWord(start: w.start, text: clean.isEmpty ? name : clean)
                }
            }
            words = Self.separateShared(words, samples, sampleRate: sampleRate)
        }
        let maxFrames = Int(Sample.maxSeconds * sampleRate)
        if samples.count > maxFrames { samples.removeLast(samples.count - maxFrames) }
        words = words.filter { $0.start < samples.count }
        guard samples.count > 100, let peak = samples.map(abs).max(), peak > 0.001 else { throw SpeechError.silent }
        let gain = 0.9 / peak
        samples = samples.map { $0 * gain }
        // aufsteigend, ohne Doppelte
        var clean: [SpeechWord] = []
        for w in words where clean.last.map({ w.start > $0.start }) ?? true { clean.append(w) }
        let name = String(SpeechMarkup.words(s.text).joined(separator: " ").prefix(24))
        return Result(sample: Sample(name: name, sampleRate: sampleRate, left: samples), words: clean)
    }

    private struct Part {
        var samples: [Float]
        var sampleRate: Double
        var marks: [(frame: Int, text: String)]
    }

    /// Sammelt die Puffer eines Sprechvorgangs (Rückrufe kommen über den Main-Thread)
    private final class Collector: @unchecked Sendable {
        var samples: [Float] = []
        var sampleRate = 22050.0
        var bytesPerFrame = 4
        var marks: [(bytes: Int, range: NSRange)] = []
        var done = false
    }

    private func speak(_ ssml: String, voice: AVSpeechSynthesisVoice) async throws -> Part {
        let utterance: AVSpeechUtterance
        if let u = AVSpeechUtterance(ssmlRepresentation: ssml) {
            utterance = u
        } else {  // ungültiges SSML: ohne Auszeichnung sprechen
            utterance = AVSpeechUtterance(string: ssml.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
        }
        utterance.voice = voice
        let synth = AVSpeechSynthesizer()
        busy.append(synth)
        defer { busy.removeAll { $0 === synth } }
        let c = Collector()
        let sourceText = ssml
        return await withCheckedContinuation { (cont: CheckedContinuation<Part, Never>) in
            let finish: @Sendable () -> Void = {
                guard !c.done else { return }
                c.done = true
                let source = sourceText as NSString
                let marks = c.marks.map { m -> (frame: Int, text: String) in
                    let raw = m.range.location + m.range.length <= source.length ? source.substring(with: m.range) : ""
                    let text = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "*{}|")))
                    return (m.bytes / max(1, c.bytesPerFrame), text)
                }
                cont.resume(returning: Part(samples: c.samples, sampleRate: c.sampleRate, marks: marks))
            }
            synth.write(utterance, toBufferCallback: { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                let n = Int(pcm.frameLength)
                if n == 0 { finish(); return }
                c.sampleRate = pcm.format.sampleRate
                c.bytesPerFrame = Int(pcm.format.streamDescription.pointee.mBytesPerFrame)
                if let f = pcm.floatChannelData {
                    c.samples += UnsafeBufferPointer(start: f[0], count: n)
                } else if let i = pcm.int16ChannelData {
                    c.samples += UnsafeBufferPointer(start: i[0], count: n).map { Float($0) / 32768 }
                }
            }, toMarkerCallback: { markers in
                for m in markers where m.mark == .word { c.marks.append((m.byteSampleOffset, m.textRange)) }
            })
            // Sicherheitsnetz, falls das Ende nie gemeldet wird
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { finish() }
        }
    }

    // MARK: Stille

    static func firstSound(_ x: [Float], sampleRate: Double) -> Int {
        let threshold: Float = 0.004
        guard let i = x.firstIndex(where: { abs($0) > threshold }) else { return 0 }
        return max(0, i - Int(sampleRate * 0.005))
    }

    static func lastSound(_ x: [Float], sampleRate: Double) -> Int? {
        let threshold: Float = 0.004
        guard let i = x.lastIndex(where: { abs($0) > threshold }) else { return nil }
        return min(x.count, i + Int(sampleRate * 0.03))
    }

    static func trim(_ x: [Float], sampleRate: Double) -> [Float] {
        guard let end = lastSound(x, sampleRate: sampleRate) else { return [] }
        let start = firstSound(x, sampleRate: sampleRate)
        return start < end ? Array(x[start..<end]) : []
    }

    /// Manche Stimmen melden mehrere Wörter an derselben Stelle („die Maschine“).
    /// Dann den Abschnitt nach Buchstabenzahl aufteilen und jede Grenze an die leiseste Stelle in der Nähe schieben.
    nonisolated static func separateShared(_ words: [SpeechWord], _ x: [Float], sampleRate: Double) -> [SpeechWord] {
        var out = words
        var i = 0
        while i < out.count {
            var j = i + 1
            while j < out.count && out[j].start <= out[i].start { j += 1 }
            let k = j - i
            if k > 1 {
                let a = out[i].start, b = j < out.count ? out[j].start : x.count
                let len = b - a
                let chars = out[i..<j].map { max(1, $0.text.count) }
                let total = chars.reduce(0, +)
                let win = max(1, Int(sampleRate * 0.005))
                var cum = 0, prev = a
                for n in 1..<k {
                    cum += chars[n - 1]
                    let target = a + len * cum / total
                    let reach = len / (2 * k)
                    var best = target, bestE = Float.greatestFiniteMagnitude
                    var p = max(prev + win * 8, target - reach)
                    while p + win <= min(b - win * 8, target + reach) && p + win <= x.count {
                        let e = x[p..<p + win].reduce(Float(0)) { $0 + $1 * $1 }
                        if e < bestE { bestE = e; best = p }
                        p += win
                    }
                    best = min(max(best, prev + 1), b - (k - n))
                    out[i + n].start = best
                    prev = best
                }
            }
            i = j
        }
        return out
    }

    /// Notlösung ohne Wortmarken: an Pausen (> 60 ms leise) trennen
    static func splitBySilence(_ x: [Float], sampleRate: Double, names: [String]) -> [SpeechWord] {
        let win = max(1, Int(sampleRate * 0.01))
        var starts: [Int] = [0]
        var quiet = 0
        var i = 0
        while i + win <= x.count {
            let e = x[i..<i + win].reduce(Float(0)) { $0 + $1 * $1 } / Float(win)
            if e < 1e-5 { quiet += 1 } else {
                if quiet >= 6, i > 0 { starts.append(i) }
                quiet = 0
            }
            i += win
        }
        return starts.enumerated().map { SpeechWord(start: $1, text: $0 < names.count ? names[$0] : "\($0 + 1)") }
    }
}

// MARK: - Presets (Wiedergabe)

public struct SpeechPreset: NamedPreset {
    public let name: String
    public let values: [Float]
    public var id: String { name }

    init(_ name: String, mode: Int = 0, tune: Int = 0, speed: Float = 1, grainMs: Float = 57, scatter: Float = 0,
         reverse: Float = 0, rows: Float = 0, attackMs: Float = 3, releaseMs: Float = 30) {
        self.name = name
        var v = SpeechParam.defaults
        func set(_ p: SpeechParam, _ x: Float) { v[p.rawValue] = x.clamped(to: 0...1) }
        set(.mode, SpeechParam.modeValue(mode))
        set(.tune, (Float(tune) / 24 + 1) / 2)
        set(.speed, (log2(speed) / 2 + 1) / 2)
        set(.grain, log(grainMs / 5) / log(40))
        set(.scatter, sqrt(scatter / 0.25))
        set(.reverse, reverse)
        set(.length, rows / 16)
        set(.attack, sqrt(max(0, attackMs / 1000 - 0.001) / 0.3))
        set(.release, sqrt(max(0, releaseMs / 1000 - 0.005) / 1.5))
        values = v
    }

    public static let all: [SpeechPreset] = [
        SpeechPreset("Natürlich"),
        SpeechPreset("Wort für Wort", mode: 1),
        SpeechPreset("Wortsalat", mode: 3, reverse: 0.2, rows: 2),
        SpeechPreset("Gedehnt", speed: 0.3, grainMs: 90, scatter: 0.02, releaseMs: 400),
        SpeechPreset("Roboter", grainMs: 9),
        SpeechPreset("Micky", tune: 12, speed: 1.3),
        SpeechPreset("Dämon", tune: -12, speed: 0.8, grainMs: 70),
        SpeechPreset("Stotterer", mode: 1, rows: 1, releaseMs: 15),
        SpeechPreset("Wolke", speed: 0.25, grainMs: 140, scatter: 0.2, attackMs: 200, releaseMs: 1200),
    ]

    public static let categories = PresetCategory.sort(all, [
        ("Sprechen", ["Natürlich", "Wort für Wort", "Stotterer", "Wortsalat"]),
        ("Stimme verfremden", ["Roboter", "Micky", "Dämon"]),
        ("Flächen", ["Gedehnt", "Wolke"]),
    ])
}
