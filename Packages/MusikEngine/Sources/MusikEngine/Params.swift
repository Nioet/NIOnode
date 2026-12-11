import DSPCore
import Foundation

public let maxTracks = Int(MK_MAX_TRACKS)
public let maxRows = Int(MK_MAX_ROWS)
public let rowsPerBeat = Int(MK_ROWS_PER_BEAT)
public let rowsPerBar = rowsPerBeat * 4
public let maxEffects = Int(MK_MAX_EFFECTS)
public let maxConnections = Int(MK_MAX_CONNECTIONS)

/// Klangparameter einer Drum-Spur. Werte sind normiert (0...1); die Abbildung auf echte
/// Einheiten passiert im C++-Kern (`mk_map_track_param`).
public enum TrackParam: Int, CaseIterable, Sendable, Identifiable {
    case tune, pitchEnv, pitchDecay, decay, fmRatio, fmAmount, fmDecay, feedback
    case noise, noiseColor, noiseDecay, drive, level, pan, clap, metal

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .tune: "Tonhöhe"
        case .pitchEnv: "Pitch-Sweep"
        case .pitchDecay: "Sweep-Zeit"
        case .decay: "Ausklang"
        case .fmRatio: "FM-Ratio"
        case .fmAmount: "FM-Menge"
        case .fmDecay: "FM-Zeit"
        case .feedback: "Feedback"
        case .noise: "Rauschen"
        case .noiseColor: "Rausch-Farbe"
        case .noiseDecay: "Rausch-Zeit"
        case .drive: "Drive"
        case .level: "Pegel"
        case .pan: "Panorama"
        case .clap: "Klatschen"
        case .metal: "Metall"
        }
    }

    public var defaultValue: Float {
        switch self {
        case .level: 0.7
        case .pan: 0.5
        case .feedback, .noise, .drive, .pitchEnv, .fmAmount, .clap, .metal: 0
        default: 0.5
        }
    }

    public func mapped(_ u: Float) -> Float { mk_map_track_param(Int32(rawValue), u) }

    public func display(_ u: Float) -> String {
        let v = mapped(u)
        switch self {
        case .tune: return Format.hertz(v)
        case .pitchEnv: return String(format: "%.0f HT", v)
        case .pitchDecay, .decay, .fmDecay, .noiseDecay: return Format.seconds(v)
        case .fmRatio: return String(format: "%.2f", v)
        case .fmAmount: return String(format: "%.1f", v)
        case .drive: return String(format: "%.1fx", v)
        case .level: return Format.decibel(v)
        case .pan:
            if abs(v) < 0.02 { return "Mitte" }
            return String(format: v < 0 ? "L %.0f" : "R %.0f", abs(v) * 100)
        case .feedback, .noise, .noiseColor: return Format.percent(u)
        case .clap: return v <= 0 ? "aus" : String(format: "%.0f Stöße", v)
        case .metal: return u < 0.01 ? "aus" : Format.percent(u)
        }
    }
}

/// Effekt-Maschinen, die in der Maschinen-Ansicht frei verkabelt werden.
public enum MachineKind: Int, CaseIterable, Codable, Sendable, Identifiable {
    case stutter = 1, crush, filter, delay, drive, ringmod, reverb, resonator
    case voice, pitch, grain, tape, pump, vocoder
    case fuzz, fold, tube

    public var id: Int { rawValue }

    public var name: String {
        switch self {
        case .stutter: "Stutter"
        case .crush: "Crush"
        case .filter: "Filter"
        case .delay: "Delay"
        case .drive: "Drive"
        case .ringmod: "Ringmod"
        case .reverb: "Hall"
        case .resonator: "Resonator"
        case .voice: "Stimme"
        case .pitch: "Pitch"
        case .grain: "Körner"
        case .tape: "Band"
        case .pump: "Pumpe"
        case .vocoder: "Vocoder"
        case .fuzz: "Fuzz"
        case .fold: "Falter"
        case .tube: "Röhre"
        }
    }

    public var summary: String {
        switch self {
        case .stutter: "Wiederholt das zuletzt Gehörte – per Taste oder Zufall"
        case .crush: "Weniger Bits, weniger Samplerate"
        case .filter: "Tiefpass → Bandpass → Hochpass mit Resonanz"
        case .delay: "Ping-Pong-Echo im Tempo"
        case .drive: "Sättigung mit Klangregler"
        case .ringmod: "Multipliziert mit einem Sinus – metallisch"
        case .reverb: "Raumhall bis Endlosfläche, ganz rechts Freeze – als Send mit Dry 0"
        case .resonator: "Gestimmte Kammfilter: macht aus Rauschen und Snares einen seltsamen Ton – Saite bis Metall"
        case .voice: "Formant-Filter: macht aus allem Vokale – den Vokal per Effekt-Pattern bewegen, und die Maschine spricht"
        case .pitch: "Tonhöhe verschieben ohne Tempo zu ändern – Mickymaus bis Dämon, Streuung macht es kaputt-körnig"
        case .grain: "Granular-Wolke: kurze Körner = Klick-Wolken, lange = verschmierte Flächen, Einfrieren hält fest"
        case .tape: "Altes Tonband: Leiern, Flattern, Sättigung, dumpfer Ton, Rauschen"
        case .pump: "Sidechain-Pumpen im Tempo – duckt auf jeden Schlag und atmet wieder auf"
        case .fuzz: "Brutal verstärkt und hart abgeschnitten – mit Gate gegen Rauschfahnen. Für Industrial-Kicks und kaputte Synths"
        case .fold: "Wavefolder: die Welle faltet zurück statt abzuschneiden – metallisch, obertonreich, gut auf Bässen"
        case .tube: "Röhre mit Box: warme, asymmetrische Sättigung, Low-Cut davor, Boxen-Tiefpass danach"
        case .vocoder: "Roboterstimme: die Stimme am Eingang formt einen Träger – interne Säge, Puls, Rauschen oder eine Spur (z. B. der Poly-Synth)"
        }
    }

    public var paramCount: Int { Int(mk_machine_param_count(Int32(rawValue))) }
    public var params: [Int] { Array(0..<paramCount) }

    public func defaultValue(_ param: Int) -> Float { mk_machine_param_default(Int32(rawValue), Int32(param)) }
    public var defaults: [Float] { params.map(defaultValue) }
    public func mapped(_ param: Int, _ u: Float) -> Float { mk_map_machine_param(Int32(rawValue), Int32(param), u) }

    /// Moment-Taster statt Regler (Stutter-Hold)
    public func isMomentary(_ param: Int) -> Bool { self == .stutter && param == 0 }

    public func label(_ param: Int) -> String {
        switch (self, param) {
        case (.stutter, 0): "Hold"
        case (.stutter, 1): "Zufall"
        case (.stutter, 2): "Länge"
        case (.stutter, 3): "Pitch-Fall"
        case (.crush, 0): "Bits"
        case (.crush, 1): "Rate"
        case (.crush, 2): "Mix"
        case (.filter, 0): "Cutoff"
        case (.filter, 1): "Resonanz"
        case (.filter, 2): "LP · BP · HP"
        case (.delay, 0): "Zeit"
        case (.delay, 1): "Feedback"
        case (.delay, 2): "Dry"
        case (.delay, 3): "Wet"
        case (.drive, 0): "Drive"
        case (.drive, 1): "Ton"
        case (.drive, 2): "Mix"
        case (.ringmod, 0): "Frequenz"
        case (.ringmod, 1): "Mix"
        case (.reverb, 0): "Größe"
        case (.reverb, 1): "Nachhall"
        case (.reverb, 2): "Dämpfung"
        case (.reverb, 3): "Pre-Delay"
        case (.reverb, 4): "Low-Cut"
        case (.reverb, 5): "Modulation"
        case (.reverb, 6): "Dry"
        case (.reverb, 7): "Wet"
        case (.resonator, 0): "Tonhöhe"
        case (.resonator, 1): "Struktur"
        case (.resonator, 2): "Ausklang"
        case (.resonator, 3): "Helligkeit"
        case (.resonator, 4): "Dry"
        case (.resonator, 5): "Wet"
        case (.voice, 0): "Vokal"
        case (.voice, 1): "Formant"
        case (.voice, 2): "Resonanz"
        case (.voice, 3): "Drive"
        case (.voice, 4): "Mix"
        case (.pitch, 0): "Halbtöne"
        case (.pitch, 1): "Fein"
        case (.pitch, 2): "Körnung"
        case (.pitch, 3): "Streuung"
        case (.pitch, 4): "Feedback"
        case (.pitch, 5): "Dry"
        case (.pitch, 6): "Wet"
        case (.grain, 0): "Größe"
        case (.grain, 1): "Dichte"
        case (.grain, 2): "Streuung"
        case (.grain, 3): "Tonhöhe"
        case (.grain, 4): "Ton-Zufall"
        case (.grain, 5): "Rückwärts"
        case (.grain, 6): "Einfrieren"
        case (.grain, 7): "Mix"
        case (.tape, 0): "Leiern"
        case (.tape, 1): "Flattern"
        case (.tape, 2): "Sättigung"
        case (.tape, 3): "Ton"
        case (.tape, 4): "Rauschen"
        case (.tape, 5): "Mix"
        case (.pump, 0): "Tiefe"
        case (.pump, 1): "Takt"
        case (.pump, 2): "Erholung"
        case (.pump, 3): "Kurve"
        case (.vocoder, 0): "Träger"
        case (.vocoder, 1): "Tonhöhe"
        case (.vocoder, 2): "Bänder"
        case (.vocoder, 3): "Reaktion"
        case (.vocoder, 4): "Formant"
        case (.vocoder, 5): "Zischlaute"
        case (.vocoder, 6): "Dry"
        case (.vocoder, 7): "Wet"
        case (.fuzz, 0): "Gain"
        case (.fuzz, 1): "Gate"
        case (.fuzz, 2): "Ton"
        case (.fuzz, 3): "Mix"
        case (.fold, 0): "Falten"
        case (.fold, 1): "Symmetrie"
        case (.fold, 2): "Ton"
        case (.fold, 3): "Mix"
        case (.tube, 0): "Drive"
        case (.tube, 1): "Wärme"
        case (.tube, 2): "Low-Cut"
        case (.tube, 3): "Box"
        case (.tube, 4): "Mix"
        default: "Parameter \(param + 1)"
        }
    }

    public func display(_ param: Int, _ u: Float) -> String {
        let v = mapped(param, u)
        switch (self, param) {
        case (.stutter, 2), (.delay, 0): return Format.noteName(rows: v)
        case (.crush, 0): return v >= 15.9 ? "aus" : String(format: "%.1f", v)
        case (.crush, 1): return v <= 1.01 ? "aus" : String(format: "÷%.1f", v)
        case (.filter, 0), (.drive, 1), (.ringmod, 0): return Format.hertz(v)
        case (.filter, 2): return u < 0.25 ? "LP" : (u > 0.75 ? "HP" : "BP")
        case (.drive, 0), (.fuzz, 0), (.fold, 0), (.tube, 0): return String(format: "%.1fx", v)
        case (.fuzz, 1): return v <= 0.0001 ? "aus" : Format.percent(u)
        case (.fuzz, 2), (.fold, 2), (.tube, 2), (.tube, 3): return Format.hertz(v)
        case (.fold, 1): return abs(v) < 0.03 ? "Mitte" : String(format: "%+.0f %%", v * 100)
        case (.reverb, 0): return String(format: "%.2fx", v)
        case (.reverb, 1): return v <= 0 ? "∞ Freeze" : Format.seconds(v)
        case (.reverb, 2), (.reverb, 4): return Format.hertz(v)
        case (.reverb, 3): return Format.seconds(v)
        case (.resonator, 0): return Format.hertz(v)
        case (.resonator, 1): return u < 0.05 ? "Saite" : (u > 0.95 ? "Metall" : Format.percent(u))
        case (.resonator, 2): return Format.seconds(v)
        case (.voice, 0):
            let vowels = ["A", "E", "I", "O", "U"]
            let pos = u * 4, i = min(3, Int(pos)), t = pos - Float(i)
            return t < 0.15 ? vowels[i] : (t > 0.85 ? vowels[i + 1] : "\(vowels[i])→\(vowels[i + 1])")
        case (.voice, 1): return abs(v - 1) < 0.02 ? "normal" : String(format: "×%.2f", v)
        case (.voice, 2): return String(format: "Q %.0f", v)
        case (.voice, 3): return String(format: "%.1fx", v)
        case (.pitch, 0), (.grain, 3): return v == 0 ? "0" : String(format: "%+.0f HT", v)
        case (.pitch, 1): return v == 0 ? "0" : String(format: "%+.0f ct", v)
        case (.pitch, 2), (.grain, 0): return Format.seconds(v)
        case (.grain, 1): return String(format: "%.0f/s", v)
        case (.grain, 2): return v < 0.005 ? "aus" : Format.seconds(v)
        case (.grain, 4): return v < 0.05 ? "aus" : String(format: "±%.1f HT", v)
        case (.grain, 6): return u > 0.5 ? "an" : "aus"
        case (.tape, 2): return String(format: "%.1fx", v)
        case (.tape, 3): return Format.hertz(v)
        case (.pump, 1): return Format.noteName(rows: v)
        case (.vocoder, 0): return VocoderCarrier(index: Int(v)).name
        case (.vocoder, 1): return Format.midiNote(Int(v))
        case (.vocoder, 2): return String(format: "%.0f", v)
        case (.vocoder, 3): return Format.seconds(v)
        case (.vocoder, 4): return abs(v - 1) < 0.02 ? "normal" : String(format: "×%.2f", v)
        default: return Format.percent(u)
        }
    }
}

/// Träger des Vocoders: interner Oszillator oder eine Spur
public enum VocoderCarrier: Equatable, Sendable {
    case saw, pulse, noise
    case track(Int)

    public static let count = Int(MK_VOCODER_CARRIER_COUNT)

    public init(index: Int) {
        switch index {
        case ...0: self = .saw
        case 1: self = .pulse
        case 2: self = .noise
        default: self = .track(min(index - 3, maxTracks - 1))
        }
    }

    public var index: Int {
        switch self {
        case .saw: 0
        case .pulse: 1
        case .noise: 2
        case .track(let t): 3 + t
        }
    }

    /// Reglerwert 0…1 (Mitte der Stufe)
    public var value: Float { (Float(index) + 0.5) / Float(Self.count) }

    public var isInternal: Bool { if case .track = self { false } else { true } }

    public var name: String {
        switch self {
        case .saw: "Säge"
        case .pulse: "Puls"
        case .noise: "Rauschen"
        case .track(let t): "Spur \(t + 1)"
        }
    }
}

/// Klangquelle einer Spur.
public enum Generator: Int, CaseIterable, Codable, Sendable, Identifiable {
    case fm = 0, slicer, bass, poly, speech, brass, wave, phys, grain, sampler, drone, chip, strings, robo

    /// Reihenfolge in Menüs und Auswahl (die Rohwerte bleiben wegen gespeicherter Projekte)
    public static let allCases: [Generator] = [.fm, .bass, .poly, .strings, .wave, .phys, .brass, .chip, .drone, .grain,
                                               .sampler, .robo, .speech, .slicer]

    public var id: Int { rawValue }

    public var name: String {
        switch self {
        case .fm: "FM-Drum"
        case .slicer: "Slicer"
        case .bass: "Bass-Synth"
        case .poly: "Poly-Synth"
        case .speech: "Sprache"
        case .brass: "Blech"
        case .wave: "Wavetable"
        case .phys: "Physik"
        case .grain: "Granular"
        case .sampler: "Sampler"
        case .drone: "Drone"
        case .chip: "Chip"
        case .strings: "Streicher"
        case .robo: "Sprachcomputer"
        }
    }

    /// Name eines neuen Generators dieser Art
    public var defaultName: String {
        switch self {
        case .fm: "Drum"
        case .slicer: "Slicer"
        case .bass: "Bass"
        case .poly: "Poly"
        case .speech: "Sprache"
        case .brass: "Blech"
        case .wave: "Wavetable"
        case .phys: "Physik"
        case .grain: "Granular"
        case .sampler: "Sampler"
        case .drone: "Drone"
        case .chip: "Chip"
        case .strings: "Streicher"
        case .robo: "Computer"
        }
    }

    /// Was der Generator kann – für das Menü „Neue Maschine“
    public var summary: String {
        switch self {
        case .fm: "Trommeln, Klicks, Metall – FM-Synthese mit Rauschen"
        case .slicer: "Sample laden und in Scheiben zerschneiden"
        case .bass: "Bass, Leads, Theremin – spielt Noten"
        case .poly: "Akkorde, Supersaw, Flächen – spielt aus einer Note ganze Akkorde"
        case .speech: "Spricht deinen Text mit Systemstimmen – Wörter per Note, dehnen, zerhacken"
        case .brass: "Trompete, Horn, Posaune, Tuba, Blechsatz – und der Braaam fürs Kino"
        case .wave: "Morpht durch Wellenformen – moderne Bässe, Leads, Hyperpop"
        case .phys: "Gezupfte Saiten, Glocken, Marimba, Holz, Spieluhr, Glas – physikalisch modelliert"
        case .grain: "Zerlegt ein Sample (oder eingebauten Klang) in Körner – Wolken, Flächen, Stottern"
        case .sampler: "Spielt ein Sample chromatisch über die Tastatur, mit Loop"
        case .drone: "Rauschen und schwebende Teiltöne – Atmosphäre, die sich langsam verändert"
        case .chip: "Puls, Dreieck, Rauschen mit Arpeggio – Sound alter Spielkonsolen"
        case .strings: "Violine bis Kontrabass, Solo bis Orchester – gestrichen, Pizzicato, Tremolo, Flageolett"
        case .robo: "Eigene Roboterstimme ohne Systemstimmen: spricht und singt deinen Text Silbe für Silbe"
        }
    }

    /// Spielt Noten (Tonhöhen-Spalte als Notenname)
    public var isMelodic: Bool { self != .fm && self != .slicer }
}

/// Parameter des Bass-Synths (normiert 0...1, Abbildung im C++-Kern).
public enum BassParam: Int, CaseIterable, Sendable, Identifiable {
    case wave, sub, detune, cutoff, reso, envAmount, envDecay, accent
    case attack, decay, sustain, release, length, glide, octave
    case shape, vibRate, vibDepth, vibDelay, wobble, waves, wavesRate

    public var id: Int { rawValue }

    public enum Group: String, CaseIterable, Sendable {
        case oscillator = "Oszillator"
        case filter = "Filter"
        case envelope = "Lautstärke"
        case play = "Spiel"
        case modulation = "Vibrato & Band"
        case waves = "Wellen"
    }

    public var group: Group {
        switch self {
        case .wave, .shape, .sub, .detune, .octave: .oscillator
        case .vibRate, .vibDepth, .vibDelay, .wobble: .modulation
        case .waves, .wavesRate: .waves
        case .cutoff, .reso, .envAmount, .envDecay, .accent: .filter
        case .attack, .decay, .sustain, .release: .envelope
        case .length, .glide: .play
        }
    }

    public var label: String {
        switch self {
        case .wave: "Wellenform"
        case .sub: "Sub"
        case .detune: "Verstimmung"
        case .cutoff: "Cutoff"
        case .reso: "Resonanz"
        case .envAmount: "Hüllkurve"
        case .envDecay: "Hk.-Zeit"
        case .accent: "Akzent"
        case .attack: "Attack"
        case .decay: "Decay"
        case .sustain: "Sustain"
        case .release: "Release"
        case .length: "Notenlänge"
        case .glide: "Glide"
        case .octave: "Oktave"
        case .shape: "Weich"
        case .vibRate: "Vibrato-Tempo"
        case .vibDepth: "Vibrato"
        case .vibDelay: "Vib.-Einsatz"
        case .wobble: "Band-Leiern"
        case .waves: "Wellen"
        case .wavesRate: "Wellen-Tempo"
        }
    }

    public var help: String {
        switch self {
        case .wave: "Sägezahn (links) bis Rechteck (rechts)"
        case .sub: "Rechteck eine Oktave tiefer – mehr Druck im Bass"
        case .detune: "Zweiter Oszillator leicht verstimmt – breiter, schwebender Klang (Reese, Pads)"
        case .cutoff: "Grundhelligkeit des Tiefpassfilters"
        case .reso: "Betont die Grenzfrequenz – hoch = quietschig (Acid)"
        case .envAmount: "Wie weit die Hüllkurve das Filter bei jeder Note öffnet"
        case .envDecay: "Wie schnell sich das Filter wieder schließt"
        case .accent: "Hohe Velocity öffnet das Filter weiter und spielt lauter (wie der Accent einer 303)"
        case .attack: "Einschwingzeit der Lautstärke"
        case .decay: "Zeit bis zum Sustain-Pegel"
        case .sustain: "Pegel, solange die Note gehalten wird"
        case .release: "Ausklingen nach dem Loslassen"
        case .length: "Wie lange eine Note gehalten wird, in 16teln – ganz rechts: bis zur nächsten Note"
        case .glide: "Gleitet von Note zu Note (Portamento)"
        case .octave: "Transponiert die ganze Spur in Oktaven"
        case .shape: "Macht die Welle weicher: Mitte = Dreieck, rechts = reiner Sinus (Theremin, Flöte)"
        case .vibRate: "Wie schnell die Tonhöhe schwingt"
        case .vibDepth: "Wie weit die Tonhöhe schwingt – leicht = Theremin, viel = Sirene"
        case .vibDelay: "Das Vibrato setzt erst nach dieser Zeit voll ein"
        case .wobble: "Tonhöhe leiert wie ein altes Tonband (Wow & Flutter) – Radiophonic-Workshop-Charakter"
        case .waves: "Filter öffnet und schließt sich im Takt – Wobble-Bass, Dubstep, DnB-Wellen"
        case .wavesRate: "Wie lang eine Welle dauert; jede Note startet die Welle neu"
        }
    }

    public var defaultValue: Float { mk_bass_param_default(Int32(rawValue)) }
    public static var defaults: [Float] { allCases.map(\.defaultValue) }
    public func mapped(_ u: Float) -> Float { mk_map_bass_param(Int32(rawValue), u) }

    public var steps: Int? {
        switch self {
        case .octave: 5
        case .wavesRate: 9
        default: nil
        }
    }

    public func display(_ u: Float) -> String {
        let v = mapped(u)
        switch self {
        case .wave: return u < 0.02 ? "Säge" : (u > 0.98 ? "Rechteck" : Format.percent(u))
        case .sub, .reso, .accent, .sustain: return Format.percent(u)
        case .detune: return v < 0.05 ? "aus" : String(format: "%.0f ct", v)
        case .cutoff: return Format.hertz(v)
        case .envAmount: return String(format: "%.1f Okt", v)
        case .envDecay, .attack, .decay, .release: return Format.seconds(v)
        case .length: return v <= 0 ? "halten" : Format.noteName(rows: v)
        case .glide: return v <= 0 ? "aus" : Format.seconds(v)
        case .octave: return v == 0 ? "0" : String(format: "%+.0f", v)
        case .shape: return u < 0.02 ? "aus" : (u > 0.98 ? "Sinus" : (abs(u - 0.5) < 0.02 ? "Dreieck" : Format.percent(u)))
        case .vibRate: return String(format: "%.1f Hz", v)
        case .vibDepth: return v < 0.005 ? "aus" : String(format: "%.2f HT", v)
        case .vibDelay: return v < 0.005 ? "sofort" : Format.seconds(v)
        case .wobble: return u < 0.01 ? "aus" : Format.percent(u)
        case .waves: return v < 0.02 ? "aus" : String(format: "%.1f Okt", v)
        case .wavesRate: return Format.noteName(rows: v)
        }
    }
}

/// Parameter des Poly-Synths (normiert 0...1, Abbildung im C++-Kern).
public enum PolyParam: Int, CaseIterable, Sendable, Identifiable {
    case saws, detune, width, wave, cutoff, reso, envAmount, envDecay
    case attack, decay, sustain, release, chord, voicing, length, octave, strum, drift

    public var id: Int { rawValue }

    public enum Group: String, CaseIterable, Sendable {
        case chord = "Akkord"
        case oscillator = "Supersaw"
        case filter = "Filter"
        case envelope = "Lautstärke"
    }

    public var group: Group {
        switch self {
        case .chord, .voicing, .strum, .length, .octave: .chord
        case .saws, .detune, .width, .wave, .drift: .oscillator
        case .cutoff, .reso, .envAmount, .envDecay: .filter
        case .attack, .decay, .sustain, .release: .envelope
        }
    }

    /// Akkorde in derselben Reihenfolge wie im C++-Kern
    public static let chordNames = ["Einzelton", "Oktave", "Quinte", "Dur", "Moll", "Sus2", "Sus4",
                                    "Dur 7", "Moll 7", "Maj 7", "Moll 9", "Add 9", "Vermindert", "Cluster"]

    public var label: String {
        switch self {
        case .saws: "Oszillatoren"
        case .detune: "Verstimmung"
        case .width: "Breite"
        case .wave: "Wellenform"
        case .cutoff: "Cutoff"
        case .reso: "Resonanz"
        case .envAmount: "Hüllkurve"
        case .envDecay: "Hk.-Zeit"
        case .attack: "Attack"
        case .decay: "Decay"
        case .sustain: "Sustain"
        case .release: "Release"
        case .chord: "Akkord"
        case .voicing: "Lage"
        case .length: "Notenlänge"
        case .octave: "Oktave"
        case .strum: "Anschlag"
        case .drift: "Drift"
        }
    }

    public var help: String {
        switch self {
        case .saws: "Wie viele Sägezähne je Ton – 1 = schlicht, 7 = fetter Supersaw"
        case .detune: "Wie weit die Oszillatoren auseinander gestimmt sind – breiter, schwebender Klang"
        case .width: "Verteilt die Oszillatoren im Stereobild"
        case .wave: "Sägezahn (links) bis Rechteck (rechts)"
        case .cutoff: "Grundhelligkeit des Tiefpassfilters"
        case .reso: "Betont die Grenzfrequenz"
        case .envAmount: "Wie weit die Filter-Hüllkurve bei jedem Akkord aufmacht"
        case .envDecay: "Wie schnell sich das Filter wieder schließt"
        case .attack: "Einschwingzeit – lang = Fläche, die langsam aufgeht"
        case .decay: "Zeit bis zum Sustain-Pegel"
        case .sustain: "Pegel, solange der Akkord gehalten wird"
        case .release: "Ausklingen – lange Release-Zeiten lassen Akkorde ineinander fließen"
        case .chord: "Welcher Akkord aus einer Tracker-Note entsteht. Tipp: mit Schritt-Werten pro Zeile wechseln"
        case .voicing: "Eng = Töne dicht beieinander, offen = Terz eine Oktave höher, weit = über drei Oktaven verteilt"
        case .length: "Wie lange ein Akkord gehalten wird, in 16teln – ganz rechts: bis zur nächsten Note"
        case .octave: "Transponiert die ganze Spur in Oktaven"
        case .strum: "Schlägt die Töne nacheinander an wie eine Gitarre"
        case .drift: "Stimmung schwankt langsam wie bei alten Analog-Synths"
        }
    }

    public var defaultValue: Float { mk_poly_param_default(Int32(rawValue)) }
    public static var defaults: [Float] { allCases.map(\.defaultValue) }
    public func mapped(_ u: Float) -> Float { mk_map_poly_param(Int32(rawValue), u) }

    /// Stufenregler (Auswahl statt Schieber)
    public var steps: Int? {
        switch self {
        case .octave: 5
        case .voicing: 3
        case .saws: 7
        default: nil
        }
    }

    public func display(_ u: Float) -> String {
        let v = mapped(u)
        switch self {
        case .saws: return "\(Int(v))"
        case .detune: return v < 0.5 ? "aus" : String(format: "±%.0f ct", v)
        case .width, .reso, .sustain, .drift: return Format.percent(u)
        case .wave: return u < 0.02 ? "Säge" : (u > 0.98 ? "Rechteck" : Format.percent(u))
        case .cutoff: return Format.hertz(v)
        case .envAmount: return String(format: "%.1f Okt", v)
        case .envDecay, .attack, .decay, .release: return Format.seconds(v)
        case .chord: return Self.chordNames[min(Self.chordNames.count - 1, Int(v))]
        case .voicing: return ["eng", "offen", "weit"][min(2, Int(v))]
        case .length: return v <= 0 ? "halten" : Format.noteName(rows: v)
        case .octave: return v == 0 ? "0" : String(format: "%+.0f", v)
        case .strum: return v < 0.001 ? "aus" : Format.seconds(v)
        }
    }

    /// Reglerstellung für Akkord Nummer `index`
    public static func chordValue(_ index: Int) -> Float {
        (Float(index) + 0.5) / Float(chordNames.count)
    }
}

/// Parameter des Blech-Generators (normiert 0...1, Abbildung im C++-Kern).
public enum BrassParam: Int, CaseIterable, Sendable, Identifiable {
    case instrument, bright, dynamic, swell, decay, release, breath, lip, vibrato, growl, mute
    case players, spread, chord, octave, length, depth, dirt, open

    public var id: Int { rawValue }

    public enum Group: String, CaseIterable, Sendable {
        case horn = "Klang"
        case play = "Spielweise"
        case section = "Satz & Akkord"
        case braaam = "Braaam"
    }

    public var group: Group {
        switch self {
        case .instrument, .bright, .dynamic, .mute: .horn
        case .swell, .decay, .release, .breath, .lip, .vibrato, .growl: .play
        case .players, .spread, .chord, .octave, .length: .section
        case .depth, .dirt, .open: .braaam
        }
    }

    public static let instrumentNames = ["Trompete", "Horn", "Posaune", "Tuba"]

    public var label: String {
        switch self {
        case .instrument: "Instrument"
        case .bright: "Helligkeit"
        case .dynamic: "Dynamik"
        case .swell: "Anblasen"
        case .decay: "Ausklingen"
        case .release: "Release"
        case .breath: "Atem"
        case .lip: "Lippen-Rutsch"
        case .vibrato: "Vibrato"
        case .growl: "Growl"
        case .mute: "Dämpfer"
        case .players: "Spieler"
        case .spread: "Verstimmung"
        case .chord: "Akkord"
        case .octave: "Oktave"
        case .length: "Notenlänge"
        case .depth: "Tiefe"
        case .dirt: "Dreck"
        case .open: "Öffnen"
        }
    }

    public var help: String {
        switch self {
        case .instrument: "Trichter und Körper: Trompete hell, Horn weich und rund, Posaune, Tuba tief"
        case .bright: "Wie viele Obertöne bei voller Lautstärke – dumpf bis schmetternd"
        case .dynamic: "Wie stark die Helligkeit der Lautstärke folgt: leise Noten (Velocity) klingen weich, laute schmettern"
        case .swell: "Einschwingzeit – kurz = Stoß, lang = langsam anschwellender Ton"
        case .decay: "Ausklingen beim Halten – ganz rechts hält der Ton"
        case .release: "Nachklingen nach dem Loslassen"
        case .breath: "Luft- und Anblasgeräusch"
        case .lip: "Der Ton rutscht beim Einsetzen von unten hinein, wie bei den Lippen"
        case .vibrato: "Vibrato, das nach dem Anblasen langsam einsetzt"
        case .growl: "Flatterzunge: knurrt und rattert – für Jazz-Growl und Monster-Hörner"
        case .mute: "Dämpfer: offen (links) bis gestopft, nasal (rechts)"
        case .players: "Spieler je Ton – 1 = Solo, 8 = ganzer Satz"
        case .spread: "Wie unterschiedlich die Spieler stimmen und einsetzen – auch Stereo-Breite"
        case .chord: "Welcher Akkord aus einer Tracker-Note entsteht"
        case .octave: "Transponiert die ganze Spur in Oktaven"
        case .length: "Wie lange ein Ton gehalten wird, in 16teln – ganz rechts: bis zur nächsten Note"
        case .depth: "Braaam: legt eine und zwei Oktaven tiefer dazu"
        case .dirt: "Braaam: Verzerrung je Ton – kratzig bis brutal"
        case .open: "Braaam: reißt die Helligkeit nach dem Anschlag auf und schließt sie langsam wieder"
        }
    }

    public var defaultValue: Float { mk_brass_param_default(Int32(rawValue)) }
    public static var defaults: [Float] { allCases.map(\.defaultValue) }
    public func mapped(_ u: Float) -> Float { mk_map_brass_param(Int32(rawValue), u) }

    public var steps: Int? {
        switch self {
        case .instrument: 4
        case .octave: 5
        case .players: 8
        default: nil
        }
    }

    public func display(_ u: Float) -> String {
        let v = mapped(u)
        switch self {
        case .instrument: return Self.instrumentNames[min(Self.instrumentNames.count - 1, Int(v))]
        case .swell, .release: return Format.seconds(v)
        case .decay: return v <= 0 ? "hält" : Format.seconds(v)
        case .lip: return v < 0.05 ? "aus" : String(format: "%.1f HT", v)
        case .vibrato: return v < 0.5 ? "aus" : String(format: "%.0f ct", v)
        case .players: return Int(v) == 1 ? "Solo" : "\(Int(v))"
        case .spread: return v < 0.5 ? "aus" : String(format: "±%.0f ct", v)
        case .chord: return PolyParam.chordNames[min(PolyParam.chordNames.count - 1, Int(v))]
        case .octave: return v == 0 ? "0" : String(format: "%+.0f", v)
        case .length: return v <= 0 ? "halten" : Format.noteName(rows: v)
        case .dirt: return u < 0.01 ? "sauber" : String(format: "%.1fx", v)
        case .open: return u < 0.01 ? "aus" : String(format: "%.1f Okt", v)
        case .depth: return u < 0.01 ? "aus" : (u < 0.5 ? "−1 Okt" : "−2 Okt")
        default: return Format.percent(u)
        }
    }
}

/// Parameter des Slicers (normiert 0...1, Abbildung im C++-Kern).
public enum SlicerParam: Int, CaseIterable, Sendable, Identifiable {
    case slices, mode, tune, length, decay, reverse, jumble, sync

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .slices: "Scheiben"
        case .mode: "Modus"
        case .tune: "Tonhöhe"
        case .length: "Länge"
        case .decay: "Ausklang"
        case .reverse: "Rückwärts"
        case .jumble: "Durcheinander"
        case .sync: "Tempo-Sync"
        }
    }

    public var help: String {
        switch self {
        case .slices: "In wie viele gleich große Stücke das Sample geschnitten wird"
        case .mode: "Schritt: Zeile 5 spielt Scheibe 5, die Tonhöhen-Spalte verschiebt. Scheibe: die Tonhöhen-Spalte wählt die Scheibe. Tonhöhe: Zeile wählt, Tonhöhen-Spalte stimmt um."
        case .tune: "Abspielgeschwindigkeit in Halbtönen"
        case .length: "Wie lange eine Scheibe klingt – unter 1 abgehackt, über 1 läuft sie in die nächste"
        case .decay: "Ausklingen jeder Scheibe"
        case .reverse: "Wahrscheinlichkeit, dass eine Scheibe rückwärts spielt"
        case .jumble: "Wahrscheinlichkeit, dass eine zufällige Scheibe spielt"
        case .sync: "An: jede Scheibe dauert genau eine 16tel im aktuellen Tempo"
        }
    }

    public var defaultValue: Float { mk_slicer_param_default(Int32(rawValue)) }
    public static var defaults: [Float] { allCases.map(\.defaultValue) }
    public func mapped(_ u: Float) -> Float { mk_map_slicer_param(Int32(rawValue), u) }

    /// Stufenschalter statt stufenloser Regler
    public var steps: Int? {
        switch self {
        case .mode: 3
        case .sync: 2
        default: nil
        }
    }

    public static let modeNames = ["Schritt", "Scheibe", "Tonhöhe"]

    public func display(_ u: Float) -> String {
        let v = mapped(u)
        switch self {
        case .slices: return "\(Int(v))"
        case .mode: return Self.modeNames[min(2, max(0, Int(v)))]
        case .tune: return v == 0 ? "0 HT" : String(format: "%+.0f HT", v)
        case .length: return String(format: "%.2f", v)
        case .decay: return v == 0 ? "aus" : Format.seconds(v)
        case .reverse, .jumble: return Format.percent(u)
        case .sync: return v > 0.5 ? "an" : "aus"
        }
    }
}

/// Kanal-Lautstärke einer Spur (Mixer im Master)
public enum ChannelVolume {
    public static let unity: Float = 0.70710677
    public static func display(_ u: Float) -> String { Format.decibel(mk_map_channel_volume(u)) }
}

public enum MasterVolume {
    public static let defaultValue: Float = 0.8
    public static func display(_ u: Float) -> String { Format.decibel(mk_map_master_volume(u)) }
}

public enum Format {
    public static func seconds(_ s: Float) -> String {
        s >= 1 ? String(format: "%.2f s", s) : String(format: "%.0f ms", s * 1000)
    }

    static func hertz(_ v: Float) -> String {
        v >= 1000 ? String(format: "%.2f kHz", v / 1000) : String(format: "%.0f Hz", v)
    }

    static func decibel(_ gain: Float) -> String {
        gain <= 0.0001 ? "-∞ dB" : String(format: "%.1f dB", 20 * log10(gain))
    }

    public static func percent(_ u: Float) -> String { String(format: "%.0f %%", u * 100) }

    /// Row-Länge als Notenwert (1 Row = 1/16).
    /// Notenname wie im Tracker (MIDI 36 = C-2)
    public static func midiNote(_ midi: Int) -> String {
        let names = ["C-", "C#", "D-", "D#", "E-", "F-", "F#", "G-", "G#", "A-", "A#", "B-"]
        let m = max(0, midi)
        return names[m % 12] + "\(m / 12 - 1)"
    }

    static func noteName(rows: Float) -> String {
        switch rows {
        case 0.125: "1/128"
        case 0.25: "1/64"
        case 0.5: "1/32"
        case 1: "1/16"
        case 1.5: "1/16."
        case 2: "1/8"
        case 3: "1/8."
        case 4: "1/4"
        case 6: "1/4."
        case 8: "1/2"
        case 12: "1/2."
        case 16: "1 Takt"
        case 32: "2 Takte"
        default: String(format: "%.2f", rows)
        }
    }
}
