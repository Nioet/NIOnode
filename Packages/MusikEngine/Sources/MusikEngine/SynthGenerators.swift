import DSPCore
import Foundation

// Die neuen Generatoren (Wavetable, Physik, Granular, Sampler, Drone, Chip, Streicher) teilen sich eine Beschreibung:
// Regler mit Namen, Gruppe und Anzeige. Werte sind normiert 0…1; die Abbildung liegt im C++-Kern.

/// Wie ein Reglerwert angezeigt wird
public enum SynthUnit: Sendable, Hashable {
    case percent, signed, seconds, hertz, cents, semis, octaves, count, chord, octave, rows, glide, perSecond, ms, q, speed, factor
    case names([String])
    /// Prozent, ganz links „aus“
    case amount
}

/// Ein Regler eines der neuen Generatoren
public struct SynthParam: Identifiable, Sendable, Hashable {
    public let generator: Generator
    public let index: Int
    public let key: String
    public let label: String
    public let help: String
    public let group: String
    public let unit: SynthUnit

    public var id: Int { index }

    public var defaultValue: Float { mk_gen_param_default(Int32(generator.rawValue), Int32(index)) }
    public func mapped(_ u: Float) -> Float { mk_map_gen_param(Int32(generator.rawValue), Int32(index), u) }

    /// Stufenschalter statt stufenloser Regler
    public var steps: Int? {
        switch unit {
        case .names(let n): n.count
        case .octave: 5
        case .count: key == "unison" ? 7 : 8
        default: nil
        }
    }

    public var isChord: Bool { unit == .chord }

    public func display(_ u: Float) -> String {
        let v = mapped(u)
        switch unit {
        case .percent: return Format.percent(u)
        case .amount: return u < 0.01 ? "aus" : Format.percent(u)
        case .signed: return abs(v) < 0.01 ? "0" : String(format: "%+.0f %%", v * 100)
        case .seconds: return Format.seconds(v)
        case .ms: return v < 0.5 ? "aus" : String(format: "%.0f ms", v)
        case .hertz: return v < 100 ? String(format: "%.2f Hz", v) : Format.hertz(v)
        case .cents: return v < 0.5 ? "aus" : String(format: "%.0f ct", v)
        case .semis: return v == 0 ? "0" : String(format: "%+.0f HT", v)
        case .octaves: return v < 0.05 ? "aus" : String(format: "%.1f Okt", v)
        case .count: return "\(Int(v))"
        case .chord: return PolyParam.chordNames[min(PolyParam.chordNames.count - 1, Int(v))]
        case .octave: return v == 0 ? "0" : String(format: "%+.0f", v)
        case .rows: return v <= 0 ? "halten" : Format.noteName(rows: v)
        case .glide: return v <= 0 ? "aus" : Format.seconds(v)
        case .perSecond: return String(format: "%.0f/s", v)
        case .q: return String(format: "Q %.0f", v)
        case .speed: return abs(v) < 0.01 ? "steht" : String(format: "%+.2f×", v)
        case .factor: return String(format: "%.2f×", v)
        case .names(let n): return n[min(n.count - 1, max(0, Int(v)))]
        }
    }

    /// Normierter Wert für einen echten Wert (für Presets): sucht die Stelle, an der der Regler ihn erreicht.
    /// `.infinity` = ganz rechts (z. B. Notenlänge „halten“).
    public func normalized(_ value: Float) -> Float {
        if value.isInfinite { return 1 }
        if let steps {
            // Stufen: Index direkt, Oktave von -2 aus
            let index = unit == .octave ? Int(value) + 2 : (unit == .count ? Int(value) - 1 : Int(value))
            return (Float(min(steps - 1, max(0, index))) + 0.5) / Float(steps)
        }
        if isChord {
            return PolyParam.chordValue(min(PolyParam.chordNames.count - 1, max(0, Int(value))))
        }
        var lo: Float = 0, hi: Float = unit == .rows ? 0.985 : 1
        if mapped(lo) >= value { return lo }
        if mapped(hi) <= value { return hi }
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if mapped(mid) < value { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }
}

extension Generator {
    /// Schlüssel zum Speichern der Regler der neuen Generatoren
    var synthKey: String? {
        switch self {
        case .wave: "wave"
        case .phys: "phys"
        case .grain: "grain"
        case .sampler: "sampler"
        case .drone: "drone"
        case .chip: "chip"
        case .strings: "strings"
        case .robo: "robo"
        default: nil
        }
    }

    /// Reglergruppe für LFOs
    public var synthSpace: ModSpace? {
        switch self {
        case .wave: .wave
        case .phys: .phys
        case .grain: .grain
        case .sampler: .sampler
        case .drone: .drone
        case .chip: .chip
        case .strings: .strings
        case .robo: .robo
        default: nil
        }
    }

    /// Spielt Sample oder eingebaute Quelle
    public var usesSample: Bool { self == .grain || self == .sampler }

    /// Regler der neuen Generatoren (leer bei den älteren)
    public var synthParams: [SynthParam] { SynthParamTable.params[self] ?? [] }

    /// Gruppen in Anzeige-Reihenfolge
    public var synthGroups: [String] {
        var seen: [String] = []
        for p in synthParams where !seen.contains(p.group) { seen.append(p.group) }
        return seen
    }

    public func synthParam(_ key: String) -> SynthParam? { synthParams.first { $0.key == key } }

    public var synthDefaults: [Float] { synthParams.map(\.defaultValue) }
}

extension ModSpace {
    /// Generator zu einer Reglergruppe der neuen Generatoren
    public var synthGenerator: Generator? {
        switch self {
        case .wave: .wave
        case .phys: .phys
        case .grain: .grain
        case .sampler: .sampler
        case .drone: .drone
        case .chip: .chip
        case .strings: .strings
        case .robo: .robo
        default: nil
        }
    }
}

enum SynthParamTable {
    static let sourceNames = ["Sample", "Fläche", "Glocken", "Rauschen", "Vokal"]

    static let params: [Generator: [SynthParam]] = {
        func make(_ g: Generator, _ list: [(String, String, String, String, SynthUnit)]) -> [SynthParam] {
            list.enumerated().map { i, e in
                SynthParam(generator: g, index: i, key: e.0, label: e.1, help: e.3, group: e.2, unit: e.4)
            }
        }
        let length = "Wie lange eine Note gehalten wird, in 16teln – ganz rechts: bis zur nächsten Note"
        let chord = "Welcher Akkord aus einer Tracker-Note entsteht"
        let octave = "Transponiert die ganze Spur in Oktaven"
        return [
            .wave: make(.wave, [
                ("table", "Tabelle", "Welle", "Welche Wellen-Sammlung: Analog (Sinus bis Rechteck), Vokal (A E I O U), Digital (wanderndes Oberton-Band), Glas, Puls, Chaos", .names(["Analog", "Vokal", "Digital", "Glas", "Puls", "Chaos"])),
                ("position", "Stelle", "Welle", "Welche Welle der Tabelle klingt – das Herz des Wavetable: langsam drehen = Klang morpht", .percent),
                ("envAmount", "Hk. → Stelle", "Bewegung", "Jede Note fährt die Stelle kurz nach oben (oder unten) und kehrt zurück", .signed),
                ("envDecay", "Hk.-Zeit", "Bewegung", "Wie schnell die Hüllkurve zurückkehrt (gilt auch fürs Filter)", .seconds),
                ("lfoRate", "LFO-Tempo", "Bewegung", "Eingebauter LFO auf die Stelle", .hertz),
                ("lfoDepth", "LFO → Stelle", "Bewegung", "Wie weit der LFO die Stelle bewegt", .amount),
                ("warp", "Verbiegen", "Welle", "Verbiegt die Phase – macht jede Welle schärfer und nasaler", .amount),
                ("crush", "Crush", "Welle", "Bit- und Ratenreduktion – digitaler Dreck für Hyperpop", .amount),
                ("unison", "Unisono", "Welle", "Oszillatoren je Ton – mehr = breiter", .count),
                ("detune", "Verstimmung", "Welle", "Wie weit die Unisono-Oszillatoren auseinander liegen", .cents),
                ("cutoff", "Cutoff", "Filter", "Tiefpassfilter", .hertz),
                ("reso", "Resonanz", "Filter", "Betont die Grenzfrequenz", .percent),
                ("filterEnv", "Hk. → Filter", "Filter", "Wie weit jede Note das Filter öffnet", .octaves),
                ("attack", "Attack", "Lautstärke", "Einschwingzeit", .seconds),
                ("decay", "Decay", "Lautstärke", "Zeit bis zum Sustain-Pegel", .seconds),
                ("sustain", "Sustain", "Lautstärke", "Pegel, solange die Note gehalten wird", .percent),
                ("release", "Release", "Lautstärke", "Ausklingen nach dem Loslassen", .seconds),
                ("chord", "Akkord", "Spiel", chord, .chord),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", length, .rows),
                ("glide", "Glide", "Spiel", "Gleitet von Note zu Note", .glide),
            ]),
            .phys: make(.phys, [
                ("model", "Modell", "Modell", "Was schwingt: gezupfte Saite, Glocke, Marimba, Holzblock, Spieluhr-Zunge oder Glas", .names(["Saite", "Glocke", "Marimba", "Holz", "Spieluhr", "Glas"])),
                ("hardness", "Härte", "Anschlag", "Weicher Filzschlägel (links) bis harter Plektrum-Anschlag (rechts)", .percent),
                ("decay", "Ausklingen", "Klang", "Wie lange der Ton nachschwingt", .seconds),
                ("tone", "Helligkeit", "Klang", "Dumpf: Höhen verklingen schnell · hell: Höhen bleiben", .percent),
                ("position", "Anschlagstelle", "Anschlag", "Wo angeschlagen wird – am Rand hell, in der Mitte hohl", .percent),
                ("inharm", "Unrein", "Klang", "Saite: schnarrt wie eine Sitar · sonst: Teiltöne verstimmen sich, klingt metallischer", .amount),
                ("body", "Korpus", "Klang", "Resonanzkörper aus Holz unter dem Klang", .amount),
                ("detune", "Schwebung", "Klang", "Zweiter Klangkörper leicht verstimmt – schwebt und wird breit", .cents),
                ("width", "Breite", "Klang", "Stereo-Breite", .percent),
                ("bow", "Streichen", "Anschlag", "Statt anzuschlagen wird gestrichen, solange die Note hält", .amount),
                ("release", "Abdämpfen", "Spiel", "Wie schnell der Ton nach dem Loslassen abgedämpft wird", .seconds),
                ("chord", "Akkord", "Spiel", chord, .chord),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", length, .rows),
                ("strum", "Strum", "Spiel", "Akkordtöne nacheinander anschlagen wie auf einer Gitarre", .ms),
            ]),
            .grain: make(.grain, [
                ("source", "Quelle", "Quelle", "Woraus die Körner geschnitten werden: geladenes Sample oder ein eingebauter Klang", .names(sourceNames)),
                ("position", "Lesestelle", "Quelle", "Wo im Klang die Körner herkommen", .percent),
                ("scan", "Wandern", "Quelle", "Die Lesestelle wandert, solange die Note hält – 1× = Originaltempo, negativ = rückwärts", .speed),
                ("spray", "Streuung", "Quelle", "Zufall der Lesestelle – mehr = Wolke statt Ton", .amount),
                ("size", "Korngröße", "Körner", "Länge eines Korns – kurz = Knistern, lang = Fläche", .seconds),
                ("density", "Dichte", "Körner", "Körner je Sekunde", .perSecond),
                ("pitchRand", "Tonhöhen-Zufall", "Körner", "Jedes Korn leicht anders gestimmt – Chor bis Chaos", .cents),
                ("reverse", "Rückwärts", "Körner", "Wahrscheinlichkeit, dass ein Korn rückwärts spielt", .amount),
                ("shape", "Fenster", "Körner", "Weich (links) bis kantig, klickend (rechts)", .percent),
                ("width", "Breite", "Körner", "Stereo-Verteilung der Körner", .percent),
                ("attack", "Attack", "Lautstärke", "Einschwingzeit", .seconds),
                ("release", "Release", "Lautstärke", "Ausklingen nach dem Loslassen", .seconds),
                ("chord", "Akkord", "Spiel", chord, .chord),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", length, .rows),
                ("tune", "Stimmung", "Spiel", "Feinstimmung des Samples in Halbtönen (C-3 spielt es in Originalhöhe)", .semis),
            ]),
            .sampler: make(.sampler, [
                ("source", "Quelle", "Quelle", "Geladenes Sample oder ein eingebauter Klang", .names(sourceNames)),
                ("tune", "Stimmung", "Quelle", "In Halbtönen – C-3 spielt das Sample in Originalhöhe", .semis),
                ("start", "Start", "Abspielen", "Wo das Sample beginnt", .percent),
                ("end", "Ende", "Abspielen", "Wo es endet (und der Loop umkehrt)", .percent),
                ("loop", "Loop", "Abspielen", "Aus: einmal abspielen · vorwärts: von vorn · pendeln: hin und her", .names(["aus", "vorwärts", "pendeln"])),
                ("reverse", "Richtung", "Abspielen", "Vorwärts oder rückwärts abspielen", .names(["vorwärts", "rückwärts"])),
                ("attack", "Attack", "Lautstärke", "Einschwingzeit", .seconds),
                ("decay", "Decay", "Lautstärke", "Zeit bis zum Sustain-Pegel", .seconds),
                ("sustain", "Sustain", "Lautstärke", "Pegel, solange die Note gehalten wird", .percent),
                ("release", "Release", "Lautstärke", "Ausklingen nach dem Loslassen", .seconds),
                ("cutoff", "Cutoff", "Filter", "Tiefpassfilter", .hertz),
                ("reso", "Resonanz", "Filter", "Betont die Grenzfrequenz", .percent),
                ("velFilter", "Anschlag → Filter", "Filter", "Leise Noten (Velocity) klingen dumpfer", .amount),
                ("crush", "Lo-Fi", "Filter", "Bit- und Ratenreduktion wie ein alter Sampler", .amount),
                ("chord", "Akkord", "Spiel", chord, .chord),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", length, .rows),
            ]),
            .drone: make(.drone, [
                ("tone", "Ton", "Klang", "Links: Rauschen durch Resonatoren (luftig) · rechts: reine Teiltöne (Orgel)", .percent),
                ("color", "Farbe", "Klang", "Dunkel (links) bis hell (rechts)", .percent),
                ("focus", "Fokus", "Klang", "Wie eng die Resonatoren sind – breit = Wind, eng = singt", .q),
                ("partials", "Teiltöne", "Klang", "Wie viele Obertöne mitklingen", .count),
                ("stretch", "Strecken", "Klang", "Teiltöne unharmonisch auseinanderziehen – metallisch, glockig", .amount),
                ("drift", "Schweben", "Bewegung", "Teiltöne werden zufällig lauter und leiser und verstimmen sich leicht", .amount),
                ("motion", "Tempo", "Bewegung", "Wie schnell sich Schweben und Filterfahrt bewegen", .hertz),
                ("sweep", "Filterfahrt", "Bewegung", "Das Filter fährt langsam auf und zu", .amount),
                ("cutoff", "Cutoff", "Bewegung", "Tiefpassfilter", .hertz),
                ("crackle", "Knistern", "Klang", "Schallplatten-Knistern", .amount),
                ("width", "Breite", "Klang", "Stereo-Breite", .percent),
                ("attack", "Attack", "Lautstärke", "Einblenden – Drones dürfen lange brauchen", .seconds),
                ("release", "Release", "Lautstärke", "Ausblenden nach dem Loslassen", .seconds),
                ("chord", "Akkord", "Spiel", chord, .chord),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", length, .rows),
            ]),
            .chip: make(.chip, [
                ("wave", "Welle", "Klang", "Pulswellen (12,5 / 25 / 50 %), Dreieck in 16 Stufen oder Rauschen – wie die Kanäle alter Konsolen", .names(["Puls 12", "Puls 25", "Puls 50", "Dreieck", "Rauschen"])),
                ("pwm", "PWM", "Klang", "Pulsbreite bewegt sich langsam – lebendiger", .amount),
                ("arp", "Arpeggio", "Arpeggio", "Spielt aus einer Note schnell einen Akkord – der klassische Chiptune-Trick", .names(["aus", "Dur", "Moll", "Okt", "Quinte", "Dur 7", "Moll 7"])),
                ("arpSpeed", "Arp-Tempo", "Arpeggio", "Wie schnell die Töne wechseln", .names(["1/16", "1/32", "1/64", "50 Hz"])),
                ("vibrato", "Vibrato", "Tonhöhe", "Wie weit die Tonhöhe schwingt (Halbtöne)", .amount),
                ("vibRate", "Vibrato-Tempo", "Tonhöhe", "Wie schnell", .hertz),
                ("sweep", "Fahrt", "Tonhöhe", "Tonhöhe fährt nach dem Anschlag hoch oder runter – Laser, Sprung, Absturz", .semis),
                ("sweepTime", "Fahrt-Zeit", "Tonhöhe", "Wie lange die Fahrt dauert", .seconds),
                ("attack", "Attack", "Lautstärke", "Einschwingzeit", .seconds),
                ("decay", "Decay", "Lautstärke", "Zeit bis zum Sustain-Pegel", .seconds),
                ("sustain", "Sustain", "Lautstärke", "Pegel, solange die Note gehalten wird", .percent),
                ("release", "Release", "Lautstärke", "Ausklingen nach dem Loslassen", .seconds),
                ("lofi", "Lo-Fi", "Klang", "Noch weniger Bits und Abtastrate", .amount),
                ("detune", "Zweiter Kanal", "Klang", "Ein zweiter Kanal spielt leicht verstimmt mit – Chorus", .cents),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", length, .rows),
                ("glide", "Glide", "Spiel", "Gleitet von Note zu Note", .glide),
            ]),
            .strings: make(.strings, [
                ("section", "Besetzung", "Ensemble", "Wie viele Spieler je Note: Solo (einer), Kammer (3), Sektion (5), Orchester (8) – mehr = breiter und weicher", .names(["Solo", "Kammer", "Sektion", "Orchester"])),
                ("body", "Instrument", "Ensemble", "Korpus und Klangfarbe: Violine, Bratsche, Cello oder Kontrabass (die Tonhöhe kommt von den Noten und der Oktave)", .names(["Violine", "Bratsche", "Cello", "Kontrabass"])),
                ("artic", "Spielweise", "Ensemble", "Gestrichen (lang), Marcato (betont), Spiccato (kurz gesprungen), Pizzicato (gezupft), Tremolo (schnelles Hin und Her), Flageolett (zarter Oberton)", .names(["Legato", "Marcato", "Spiccato", "Pizz", "Tremolo", "Flageol."])),
                ("pressure", "Bogendruck", "Bogen", "Weich und rund (links) bis kratzig und aggressiv (rechts) – beim Pizzicato: wie hart gezupft wird", .percent),
                ("position", "Kontaktstelle", "Bogen", "Am Griffbrett: dunkel und hauchig (sul tasto) · am Steg: glasig und schneidend (sul ponticello)", .percent),
                ("air", "Bogenrauschen", "Bogen", "Wie viel Rauschen der Bogen auf der Saite macht", .amount),
                ("detune", "Streuung", "Ensemble", "Wie unterschiedlich die Spieler stimmen – mehr = breiter, schwebender Chor", .cents),
                ("vibrato", "Vibrato", "Vibrato", "Wie weit die Tonhöhe schwingt – jeder Spieler etwas anders", .amount),
                ("vibRate", "Vibrato-Tempo", "Vibrato", "Wie schnell", .hertz),
                ("vibDelay", "Vib.-Einsatz", "Vibrato", "Vibrato setzt erst nach dieser Zeit ein, wie bei echten Spielern", .seconds),
                ("tremRate", "Tremolo-Tempo", "Vibrato", "Tempo des Bogen-Tremolos (Spielweise Tremolo)", .hertz),
                ("cutoff", "Helligkeit", "Klang", "Tiefpassfilter – leise Noten (Velocity) klingen automatisch dunkler", .hertz),
                ("width", "Breite", "Klang", "Stereo-Breite: die Spieler sitzen von links nach rechts verteilt", .percent),
                ("attack", "Attack", "Lautstärke", "Anstreichen – kurz für Akzente, lang für Flächen, die einschweben", .seconds),
                ("release", "Release", "Lautstärke", "Ausklingen nach dem Loslassen", .seconds),
                ("chord", "Akkord", "Spiel", chord, .chord),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", length, .rows),
                ("glide", "Portamento", "Spiel", "Gleitet einstimmig von Note zu Note, wie ein Finger auf der Saite", .glide),
            ]),
            .robo: make(.robo, [
                ("mode", "Abspielen", "Sprechen", "Satz: jede Note spricht den ganzen Text · Wort: jede Note das nächste Wort · Silbe: jede Note die nächste Silbe, der Vokal hält so lange wie die Note – so singt der Computer · Zufall: ein zufälliges Wort", .names(["Satz", "Wort", "Silbe", "Zufall"])),
                ("speed", "Tempo", "Sprechen", "Wie schnell gesprochen wird", .factor),
                ("formant", "Kopfgröße", "Stimme", "Verschiebt die Formanten: links riesig und tief, rechts klein und hell – unabhängig von der Tonhöhe", .signed),
                ("source", "Quelle", "Stimme", "Säge: klassischer Sprachchip · Puls: härter, nasal · Mensch: simulierter Sprechapparat (Lunge, Stimmlippen, Zunge, Lippen, Nase) – Kopfgröße wählt Mann, Frau oder Kind · Flüstern: ohne Ton", .names(["Säge", "Puls", "Mensch", "Flüstern"])),
                ("intonation", "Sprachmelodie", "Stimme", "Links monoton wie ein Roboter, rechts mit Betonung, Satzmelodie und Frage-Anstieg", .amount),
                ("smooth", "Verschleifen", "Stimme", "Wie schnell ein Laut in den nächsten übergeht: links abgehackt, Mitte natürlich, rechts weich verschliffen", .percent),
                ("lofi", "Lo-Fi", "Maschine", "Weniger Bits und Abtastrate – wie die Sprachchips aus den 80ern", .amount),
                ("ring", "Ringmod", "Maschine", "Metallischer Ringmodulator – die klassische Science-Fiction-Roboterstimme", .amount),
                ("vibrato", "Vibrato", "Stimme", "Tonhöhe schwingt – für singende Roboter", .amount),
                ("jitter", "Zittern", "Stimme", "Unruhige, kaputte Stimme", .amount),
                ("breath", "Hauch", "Stimme", "Luft in der Stimme", .amount),
                ("bright", "Helligkeit", "Maschine", "Tiefpassfilter", .hertz),
                ("release", "Release", "Spiel", "Ausklingen nach dem letzten Laut", .seconds),
                ("chord", "Akkord", "Spiel", "Roboter-Chor: mehrere Stimmen im Akkord sprechen gleichzeitig", .chord),
                ("octave", "Oktave", "Spiel", octave, .octave),
                ("length", "Notenlänge", "Spiel", "Wie lange gesprochen wird (bei „Silbe“: wie lange der Vokal hält) – ganz rechts: bis zum Ende", .rows),
                ("glide", "Glide", "Spiel", "Gleitet von Note zu Note", .glide),
            ]),
        ]
    }()
}

// MARK: - Presets

/// Startklang für einen der neuen Generatoren; Werte in echten Einheiten (Hz, s, Cent, Index …).
public struct SynthPreset: NamedPreset {
    public let name: String
    public let generator: Generator
    public let values: [Float]
    /// Sprachcomputer: Text, den das Preset mitbringt (nil = Text der Spur bleibt)
    public let text: String?
    public var id: String { name }

    init(_ name: String, _ generator: Generator, _ settings: KeyValuePairs<String, Float>, text: String? = nil) {
        self.name = name
        self.generator = generator
        self.text = text
        var v = generator.synthDefaults
        for (key, value) in settings {
            guard let p = generator.synthParam(key) else {
                assertionFailure("Unbekannter Regler \(key) in Preset \(name)")
                continue
            }
            v[p.index] = p.normalized(value).clamped(to: 0...1)
        }
        values = v
    }
}

extension Voice {
    /// Regler eines der neuen Generatoren (normiert, mit Standardwerten aufgefüllt)
    public func synthValues(_ generator: Generator) -> [Float] {
        let defaults = generator.synthDefaults
        guard let key = generator.synthKey, let stored = synth[key] else { return defaults }
        return defaults.indices.map { $0 < stored.count ? stored[$0].clamped(to: 0...1) : defaults[$0] }
    }

    public subscript(_ p: SynthParam) -> Float {
        get { synthValues(p.generator)[p.index] }
        set {
            guard let key = p.generator.synthKey else { return }
            var v = synthValues(p.generator)
            v[p.index] = newValue.clamped(to: 0...1)
            synth[key] = v
        }
    }

    public mutating func setSynthValues(_ generator: Generator, _ values: [Float]) {
        guard let key = generator.synthKey else { return }
        synth[key] = values
    }
}
