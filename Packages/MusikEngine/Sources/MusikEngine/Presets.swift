import Foundation

/// Alles, was einen Namen hat und sich in einem Preset-Menü einsortieren lässt.
public protocol NamedPreset: Identifiable, Sendable { var name: String { get } }

/// Eine Rubrik im Preset-Menü (z. B. „Kicks“).
public struct PresetCategory<P: NamedPreset>: Identifiable, Sendable {
    public let name: String
    public let presets: [P]
    public var id: String { name }

    /// Sortiert `pool` nach Namenslisten; was in keiner Liste steht, landet unter „Weitere“.
    static func sort(_ pool: [P], _ spec: [(String, [String])]) -> [PresetCategory<P>] {
        var used = Set<String>()
        var result: [PresetCategory<P>] = spec.map { name, names in
            let presets = names.compactMap { n in pool.first { $0.name == n } }
            used.formUnion(presets.map(\.name))
            return PresetCategory(name: name, presets: presets)
        }
        let rest = pool.filter { !used.contains($0.name) }
        if !rest.isEmpty { result.append(PresetCategory(name: "Weitere", presets: rest)) }
        return result.filter { !$0.presets.isEmpty }
    }

    /// Rubriken je Stadt – Reihenfolge wie bei den Kits
    static func kits(_ list: [(String, [P])]) -> [PresetCategory<P>] {
        list.map { PresetCategory(name: $0.0, presets: $0.1) }
    }
}

/// Startpunkte für die FM-Drum-Stimme. Werte werden in echten Einheiten angegeben
/// und auf die normierten Parameter des Kerns umgerechnet.
public struct VoicePreset: NamedPreset {
    public let name: String
    public let values: [Float]
    /// Anteil, der in der Standard-Verkabelung ans Delay geht
    public let send: Float
    public var id: String { name }

    init(_ name: String,
         tune hz: Float, sweep: Float = 0, sweepMs: Float = 30, decayMs: Float,
         ratio: Float = 1, fm: Float = 0, fmMs: Float = 50, feedback: Float = 0,
         noise: Float = 0, color: Float = 0.5, noiseMs: Float = 50,
         drive: Float = 1, gain: Float = 0.6, pan: Float = 0, send: Float = 0,
         clap bursts: Int = 0, metal: Float = 0) {
        self.name = name
        var v = TrackParam.allCases.map(\.defaultValue)
        func set(_ p: TrackParam, _ x: Float) { v[p.rawValue] = x.clamped(to: 0...1) }
        set(.tune, log(hz / 20) / log(100))
        set(.pitchEnv, sweep / 48)
        set(.pitchDecay, log(max(sweepMs, 1)) / log(300))
        set(.decay, log(max(decayMs, 5) / 5) / log(400))
        set(.fmRatio, log(ratio / 0.25) / log(64))
        set(.fmAmount, sqrt(max(fm, 0) / 12))
        set(.fmDecay, log(max(fmMs, 2) / 2) / log(500))
        set(.feedback, feedback / 1.5)
        set(.noise, noise)
        set(.noiseColor, color)
        set(.noiseDecay, log(max(noiseMs, 5) / 5) / log(400))
        set(.drive, sqrt(max(drive - 1, 0) / 19))
        set(.level, sqrt(gain / 1.2))
        set(.pan, (pan + 1) / 2)
        set(.clap, bursts < 2 ? 0 : (Float(bursts - 2) + 0.5) / 4)
        set(.metal, metal)
        self.send = send
        values = v
    }

    public static let all: [VoicePreset] = [
        // Klassischer Techno-Kick: tiefer Grundton, kurzer harter Sweep, knapper Klick, satt angezerrt
        VoicePreset("Kick", tune: 50, sweep: 28, sweepMs: 22, decayMs: 240, ratio: 1, fm: 0.25, fmMs: 6,
                    noise: 0.06, color: 0.75, noiseMs: 5, drive: 4, gain: 0.85),
        VoicePreset("Kick lang", tune: 46, sweep: 30, sweepMs: 35, decayMs: 450, ratio: 1, fm: 0.6, fmMs: 15,
                    noise: 0.03, color: 0.2, noiseMs: 20, drive: 3, gain: 0.8),
        VoicePreset("Snare", tune: 190, sweep: 12, sweepMs: 20, decayMs: 140, ratio: 1.47, fm: 2, fmMs: 30,
                    feedback: 0.3, noise: 0.6, color: 0.7, noiseMs: 180, drive: 2, gain: 0.55, pan: 0.05, send: 0.1),
        VoicePreset("Hat", tune: 400, decayMs: 45, ratio: 7.3, fm: 6, fmMs: 40,
                    noise: 0.55, color: 0.95, noiseMs: 40, drive: 1.5, gain: 0.35, pan: 0.2, send: 0.1),
        VoicePreset("Click", tune: 1500, sweep: 24, sweepMs: 3, decayMs: 12, ratio: 3.5, fm: 3, fmMs: 5,
                    noise: 0.1, color: 1, noiseMs: 5, drive: 4, gain: 0.45, pan: -0.3, send: 0.25),
        VoicePreset("Metall", tune: 220, decayMs: 700, ratio: 3.41, fm: 4, fmMs: 300, feedback: 0.4,
                    drive: 1.5, gain: 0.35, pan: 0.4, send: 0.35),
        VoicePreset("Zap", tune: 120, sweep: 44, sweepMs: 60, decayMs: 120, ratio: 2, fm: 5, fmMs: 80,
                    feedback: 0.8, drive: 6, gain: 0.4, pan: -0.4, send: 0.2),
        VoicePreset("Blip", tune: 660, decayMs: 90, ratio: 2, fm: 1.2, fmMs: 60,
                    gain: 0.35, pan: 0.1, send: 0.45),
        VoicePreset("Noise", tune: 80, decayMs: 60, noise: 1, color: 0.5, noiseMs: 250,
                    drive: 8, gain: 0.3, pan: 0, send: 0.15),
        VoicePreset("Sub", tune: 40, sweep: 5, sweepMs: 80, decayMs: 1200, ratio: 0.5, fm: 0.4, fmMs: 300,
                    drive: 2, gain: 0.7),
        VoicePreset("Glas", tune: 1200, decayMs: 400, ratio: 5.19, fm: 2.5, fmMs: 400, feedback: 0.2,
                    gain: 0.3, pan: 0.5, send: 0.5),
        VoicePreset("Knirsch", tune: 300, sweep: 8, sweepMs: 10, decayMs: 30, ratio: 11.2, fm: 10, fmMs: 25,
                    feedback: 1.4, noise: 0.3, color: 0.8, noiseMs: 30, drive: 12, gain: 0.35, pan: -0.2),
        VoicePreset("Tom", tune: 110, sweep: 14, sweepMs: 60, decayMs: 300, ratio: 1, fm: 0.8, fmMs: 40,
                    drive: 1.8, gain: 0.55, send: 0.15),
        // Mikro-Klänge für feine Klick-Rhythmen: sehr kurz, leise, mit Ratchets und Chance spielen
        VoicePreset("Mikroklick", tune: 2600, sweep: 12, sweepMs: 1, decayMs: 5, ratio: 4.1, fm: 2, fmMs: 2,
                    noise: 0.2, color: 1, noiseMs: 5, drive: 2, gain: 0.3, pan: 0.3),
        VoicePreset("Knister", tune: 900, decayMs: 5, noise: 1, color: 0.9, noiseMs: 6,
                    drive: 6, gain: 0.25, pan: -0.35, send: 0.1),
        VoicePreset("Tropfen", tune: 1100, sweep: 10, sweepMs: 8, decayMs: 40, ratio: 1, fm: 0.3, fmMs: 10,
                    gain: 0.35, pan: 0.2, send: 0.3),
        VoicePreset("Zahnrad", tune: 3200, decayMs: 8, ratio: 9.7, fm: 8, fmMs: 6, feedback: 0.9,
                    drive: 3, gain: 0.25, pan: -0.15),
        // Klatschen: Rauschen in schnellen Stößen, danach ein kurzer Raum
        VoicePreset("Clap", tune: 1200, decayMs: 8, noise: 1, color: 0.62, noiseMs: 160,
                    drive: 1.5, gain: 0.55, send: 0.1, clap: 3),
        VoicePreset("808-Clap", tune: 900, decayMs: 6, noise: 1, color: 0.55, noiseMs: 320,
                    drive: 1.2, gain: 0.5, send: 0.15, clap: 4),
        VoicePreset("Snap", tune: 1800, sweep: 6, sweepMs: 4, decayMs: 25, ratio: 2.1, fm: 2, fmMs: 8,
                    noise: 0.8, color: 0.75, noiseMs: 60, drive: 2, gain: 0.5, clap: 2),
        // Becken & Hats: sechs Rechtecke (Metall) plus helles Rauschen
        VoicePreset("Crash", tune: 420, decayMs: 2000, noise: 0.45, color: 0.92, noiseMs: 2000,
                    drive: 1.3, gain: 0.32, pan: -0.2, send: 0.1, metal: 1),
        VoicePreset("Ride", tune: 560, decayMs: 1000, ratio: 2.3, fm: 1.2, fmMs: 600,
                    noise: 0.15, color: 0.95, noiseMs: 300, gain: 0.3, pan: 0.25, metal: 0.85),
        VoicePreset("Offene Hat", tune: 640, decayMs: 320, noise: 0.4, color: 0.95, noiseMs: 260,
                    gain: 0.3, pan: 0.15, metal: 1),
        VoicePreset("808-Hat", tune: 640, decayMs: 45, noise: 0.3, color: 0.95, noiseMs: 40,
                    gain: 0.32, pan: 0.15, metal: 1),
        VoicePreset("Cowbell", tune: 540, decayMs: 220, gain: 0.35, metal: 0.5),
    ]

    /// Berlin-Underground-Techno: dunkel, trocken, angezerrt – aufeinander abgestimmt (Kick und Rumble
    /// auf demselben Grundton, Snare/Clap/Rim im selben Raum, Hats mit gleicher Metall-Farbe).
    public static let berlin: [VoicePreset] = [
        // Kick: tiefer 909-artiger Körper, harter kurzer Sweep, deutlich angezerrt
        VoicePreset("Berlin Kick", tune: 47, sweep: 26, sweepMs: 26, decayMs: 330, ratio: 1, fm: 0.35, fmMs: 7,
                    noise: 0.08, color: 0.8, noiseMs: 5, drive: 6, gain: 0.9),
        // Rumble: gleicher Grundton, langer, zerrender Ausklang – leise zwischen die Kicks setzen, gern mit Hall + Filter
        VoicePreset("Rumble", tune: 47, sweep: 6, sweepMs: 40, decayMs: 900, ratio: 0.5, fm: 0.8, fmMs: 400,
                    feedback: 0.3, noise: 0.05, color: 0.2, noiseMs: 300, drive: 9, gain: 0.45, send: 0.35),
        // Industrial-Kick: kurzer Schlag, viel Zerre und Klick
        VoicePreset("Industrial Kick", tune: 54, sweep: 36, sweepMs: 14, decayMs: 190, ratio: 1, fm: 0.9, fmMs: 5,
                    feedback: 0.2, noise: 0.18, color: 0.9, noiseMs: 8, drive: 16, gain: 0.8),
        // Snare: zwei Körper-Töne (FM 1,6) plus helles, trockenes Rauschen
        VoicePreset("Berlin Snare", tune: 185, sweep: 9, sweepMs: 14, decayMs: 120, ratio: 1.6, fm: 1.1, fmMs: 40,
                    noise: 0.68, color: 0.72, noiseMs: 210, drive: 3, gain: 0.55, send: 0.15),
        // Industrial-Snare: metallisch-kaputt, viel Feedback und Zerre
        VoicePreset("Stahl-Snare", tune: 230, sweep: 14, sweepMs: 8, decayMs: 90, ratio: 2.7, fm: 4, fmMs: 35,
                    feedback: 0.9, noise: 0.75, color: 0.85, noiseMs: 160, drive: 12, gain: 0.45, send: 0.2),
        // Clap im dunklen Raum: drei Stöße, langer Rauschschwanz mit Hall-Anteil
        VoicePreset("Kellerclap", tune: 1100, decayMs: 8, noise: 1, color: 0.58, noiseMs: 260,
                    drive: 2, gain: 0.5, pan: -0.05, send: 0.35, clap: 3),
        VoicePreset("Rim", tune: 820, sweep: 8, sweepMs: 3, decayMs: 28, ratio: 2.4, fm: 2.5, fmMs: 12,
                    noise: 0.12, color: 0.9, noiseMs: 6, drive: 3, gain: 0.4, pan: 0.25, send: 0.25),
        // Hats: Metall (sechs Rechtecke) plus Rauschen, trocken und kurz bzw. offen
        VoicePreset("Berlin Hat", tune: 700, decayMs: 32, noise: 0.45, color: 0.97, noiseMs: 30,
                    drive: 1.5, gain: 0.3, pan: 0.18, metal: 0.75),
        VoicePreset("Berlin Open Hat", tune: 700, decayMs: 380, noise: 0.5, color: 0.97, noiseMs: 300,
                    drive: 1.3, gain: 0.26, pan: 0.18, send: 0.1, metal: 0.8),
        VoicePreset("Shaker", tune: 900, decayMs: 5, noise: 1, color: 0.9, noiseMs: 60,
                    drive: 1.2, gain: 0.22, pan: -0.25),
        // Percussion: rostiges Metall, gut mit Wahrscheinlichkeit und Delay
        VoicePreset("Rost-Perc", tune: 330, sweep: 4, sweepMs: 10, decayMs: 170, ratio: 3.53, fm: 5, fmMs: 90,
                    feedback: 0.6, noise: 0.05, color: 0.8, noiseMs: 20, drive: 4, gain: 0.32, pan: -0.3, send: 0.4),
        VoicePreset("Berlin Ride", tune: 520, decayMs: 900, ratio: 2.3, fm: 1, fmMs: 500,
                    noise: 0.2, color: 0.96, noiseMs: 400, gain: 0.24, pan: 0.3, send: 0.1, metal: 0.9),
    ]

    /// London, Drum & Bass (~174 BPM): knackige Snare mit Ghost-Notes, kurzer Kick, Break-Becken, darunter Sub
    public static let london: [VoicePreset] = [
        VoicePreset("Jungle Kick", tune: 55, sweep: 20, sweepMs: 15, decayMs: 180, ratio: 1, fm: 0.3, fmMs: 5,
                    noise: 0.1, color: 0.85, noiseMs: 6, drive: 3, gain: 0.85),
        // Snare: hoher, harter Körper und viel Rauschen – der Knall auf 2 und 4
        VoicePreset("DnB Snare", tune: 210, sweep: 12, sweepMs: 10, decayMs: 110, ratio: 1.5, fm: 1.4, fmMs: 25,
                    noise: 0.8, color: 0.8, noiseMs: 180, drive: 5, gain: 0.6, send: 0.2),
        // gleiche Snare ganz leise und kurz – die Füllnoten dazwischen
        VoicePreset("Ghost Snare", tune: 210, sweep: 6, sweepMs: 8, decayMs: 50, ratio: 1.5, fm: 1, fmMs: 15,
                    noise: 0.6, color: 0.8, noiseMs: 60, drive: 2, gain: 0.25, pan: -0.1),
        VoicePreset("Break Hat", tune: 760, decayMs: 25, noise: 0.5, color: 0.97, noiseMs: 22,
                    drive: 1.5, gain: 0.28, pan: -0.15, metal: 0.7),
        VoicePreset("Break-Ride", tune: 600, decayMs: 700, ratio: 2.3, fm: 1, fmMs: 400,
                    noise: 0.25, color: 0.95, noiseMs: 350, gain: 0.2, pan: 0.25, send: 0.1, metal: 0.85),
        VoicePreset("Rimshot", tune: 900, sweep: 6, sweepMs: 2, decayMs: 22, ratio: 2.6, fm: 3, fmMs: 8,
                    noise: 0.15, color: 0.9, noiseMs: 5, drive: 4, gain: 0.38, pan: 0.3, send: 0.2),
        // tiefer, langer Sub-Stoß unter dem Kick (808-artig)
        VoicePreset("Sub-Stoß", tune: 41, sweep: 12, sweepMs: 30, decayMs: 1100, ratio: 0.5, fm: 0.2, fmMs: 200,
                    drive: 2.5, gain: 0.6),
    ]

    /// Glasgow, Hyperpop / Wonky (~150 BPM): gummiartig, metallisch-glänzend, stark verzerrt, Trap-Hat-Rolls
    public static let glasgow: [VoicePreset] = [
        // Kick mit langem Pitch-Sweep: federt wie Gummi
        VoicePreset("Gummi-Kick", tune: 60, sweep: 40, sweepMs: 40, decayMs: 260, ratio: 1, fm: 0.5, fmMs: 10,
                    feedback: 0.2, drive: 14, gain: 0.85),
        // Snare aus glänzendem, quietschendem FM-Metall
        VoicePreset("Latex-Snare", tune: 320, sweep: 24, sweepMs: 18, decayMs: 140, ratio: 1.41, fm: 6, fmMs: 60,
                    feedback: 0.5, noise: 0.4, color: 0.9, noiseMs: 90, drive: 10, gain: 0.5, send: 0.2),
        VoicePreset("Glitzer-Clap", tune: 1500, decayMs: 6, noise: 1, color: 0.75, noiseMs: 140,
                    drive: 3, gain: 0.5, send: 0.3, clap: 4),
        VoicePreset("Trap-Hat", tune: 900, decayMs: 18, noise: 0.5, color: 0.98, noiseMs: 15,
                    gain: 0.26, pan: 0.2, metal: 0.8),
        // Tropfen nach oben: kurzer Pitch-Sprung, rund
        VoicePreset("Blase", tune: 500, sweep: 30, sweepMs: 25, decayMs: 90, ratio: 1, fm: 0.8, fmMs: 30,
                    gain: 0.4, pan: -0.2, send: 0.2),
        VoicePreset("Chrom-Ping", tune: 1760, decayMs: 350, ratio: 3.5, fm: 2, fmMs: 300, feedback: 0.3,
                    gain: 0.25, pan: 0.3, send: 0.45),
        // gespannte Stahlfeder: metallisches Boing
        VoicePreset("Stahlfeder", tune: 140, sweep: 36, sweepMs: 80, decayMs: 200, ratio: 5.3, fm: 9, fmMs: 120,
                    feedback: 1, drive: 8, gain: 0.35, send: 0.3),
    ]

    /// Tokyo, Shibuya-kei und Kawaii-Elektropop (~128 BPM): sauberer Four-to-the-floor, Bossa-Rim,
    /// Disco-Hats, Spielzeug-Glöckchen und Bonbon-Blips
    public static let tokyo: [VoicePreset] = [
        VoicePreset("Tokyo Kick", tune: 52, sweep: 22, sweepMs: 20, decayMs: 220, ratio: 1, fm: 0.2, fmMs: 5,
                    noise: 0.05, color: 0.8, noiseMs: 4, drive: 2.5, gain: 0.85),
        VoicePreset("Pop-Clap", tune: 1300, decayMs: 7, noise: 1, color: 0.68, noiseMs: 150,
                    drive: 1.5, gain: 0.5, send: 0.25, clap: 3),
        VoicePreset("Bossa-Rim", tune: 1000, sweep: 5, sweepMs: 2, decayMs: 20, ratio: 2.2, fm: 2, fmMs: 6,
                    noise: 0.1, color: 0.9, noiseMs: 4, gain: 0.38, pan: -0.3, send: 0.15),
        VoicePreset("Disco-Hat", tune: 680, decayMs: 220, noise: 0.45, color: 0.96, noiseMs: 180,
                    gain: 0.25, pan: 0.2, metal: 0.7),
        VoicePreset("Spielzeug-Glocke", tune: 1320, decayMs: 250, ratio: 4, fm: 1.5, fmMs: 200,
                    gain: 0.28, pan: 0.35, send: 0.35),
        VoicePreset("Bonbon-Blip", tune: 990, sweep: 12, sweepMs: 6, decayMs: 60, ratio: 2, fm: 1, fmMs: 40,
                    gain: 0.3, pan: -0.2, send: 0.3),
        VoicePreset("Tokyo Cowbell", tune: 560, decayMs: 160, gain: 0.3, pan: 0.25, send: 0.15, metal: 0.55),
        VoicePreset("Conga", tune: 260, sweep: 8, sweepMs: 20, decayMs: 160, ratio: 1, fm: 0.4, fmMs: 20,
                    gain: 0.4, pan: -0.35),
    ]

    /// Köln, Minimal (~124 BPM): knapper runder Kick, Mikro-Klicks, Holz, gedubbte Perkussion mit viel Delay
    public static let cologne: [VoicePreset] = [
        VoicePreset("Köln Kick", tune: 50, sweep: 14, sweepMs: 12, decayMs: 170, ratio: 1, fm: 0.15, fmMs: 3,
                    noise: 0.04, color: 0.9, noiseMs: 3, drive: 1.8, gain: 0.85),
        VoicePreset("Mikro-Snare", tune: 260, sweep: 6, sweepMs: 6, decayMs: 45, ratio: 1.7, fm: 1, fmMs: 10,
                    noise: 0.5, color: 0.85, noiseMs: 50, gain: 0.35, send: 0.25),
        VoicePreset("Klick-Hat", tune: 900, decayMs: 10, noise: 0.6, color: 0.99, noiseMs: 8,
                    gain: 0.25, pan: 0.25, metal: 0.6),
        VoicePreset("Holzklick", tune: 1400, sweep: 10, sweepMs: 2, decayMs: 15, ratio: 1.5, fm: 1.5, fmMs: 4,
                    gain: 0.35, pan: -0.3, send: 0.3),
        // Perkussion für die Delay-Schleife: kurz angeschlagen, glockig
        VoicePreset("Dub-Perc", tune: 420, sweep: 4, sweepMs: 10, decayMs: 120, ratio: 2.76, fm: 2, fmMs: 60,
                    feedback: 0.2, gain: 0.3, pan: 0.35, send: 0.55),
        VoicePreset("Bleep", tune: 1046, decayMs: 70, ratio: 1, fm: 0.2, fmMs: 30, gain: 0.22, pan: -0.15, send: 0.5),
        VoicePreset("Knack", tune: 2000, decayMs: 4, noise: 1, color: 0.7, noiseMs: 4, gain: 0.3, pan: 0.1),
        VoicePreset("Klopfer", tune: 90, sweep: 10, sweepMs: 15, decayMs: 90, ratio: 1, fm: 0.6, fmMs: 12,
                    gain: 0.4, pan: -0.2, send: 0.2),
    ]

    /// Detroit, Techno (~130 BPM): Drum-Machine-Klassiker – runder Kick, Clap, 16tel-Hats, Ride
    public static let detroit: [VoicePreset] = [
        VoicePreset("Detroit Kick", tune: 48, sweep: 24, sweepMs: 30, decayMs: 300, ratio: 1, fm: 0.3, fmMs: 6,
                    noise: 0.07, color: 0.8, noiseMs: 5, drive: 3, gain: 0.85),
        VoicePreset("Detroit Clap", tune: 1150, decayMs: 7, noise: 1, color: 0.62, noiseMs: 200,
                    drive: 1.8, gain: 0.5, send: 0.25, clap: 3),
        VoicePreset("Detroit Snare", tune: 200, sweep: 10, sweepMs: 12, decayMs: 130, ratio: 1.55, fm: 1, fmMs: 35,
                    noise: 0.6, color: 0.75, noiseMs: 190, drive: 2, gain: 0.5, send: 0.15),
        VoicePreset("Detroit Hat", tune: 680, decayMs: 35, noise: 0.4, color: 0.96, noiseMs: 30,
                    gain: 0.28, pan: 0.15, metal: 0.75),
        VoicePreset("Detroit Open Hat", tune: 680, decayMs: 300, noise: 0.45, color: 0.96, noiseMs: 260,
                    gain: 0.24, pan: 0.15, metal: 0.78),
        VoicePreset("Detroit Ride", tune: 540, decayMs: 1000, ratio: 2.3, fm: 1.1, fmMs: 600,
                    noise: 0.2, color: 0.95, noiseMs: 450, gain: 0.2, pan: -0.25, send: 0.1, metal: 0.88),
    ]

    /// Alle FM-Klänge (Grundausstattung + Kits)
    public static let everything: [VoicePreset] = all + berlin + london + glasgow + tokyo + cologne + detroit

    /// Preset-Menü nach Instrument sortiert – vom Kick bis zum Glitch
    public static let categories = PresetCategory.sort(everything, [
        ("Kicks", ["Kick", "Kick lang", "Berlin Kick", "Industrial Kick", "Jungle Kick", "Gummi-Kick", "Tokyo Kick",
                   "Köln Kick", "Detroit Kick",
                   "Rumble", "Sub", "Sub-Stoß"]),
        ("Snares & Claps", ["Snare", "Berlin Snare", "Stahl-Snare", "DnB Snare", "Ghost Snare", "Latex-Snare",
                            "Detroit Snare", "Mikro-Snare",
                            "Rim", "Rimshot", "Bossa-Rim", "Snap",
                            "Clap", "808-Clap", "Kellerclap", "Glitzer-Clap", "Pop-Clap", "Detroit Clap"]),
        ("Hats & Becken", ["Hat", "808-Hat", "Berlin Hat", "Detroit Hat", "Break Hat", "Trap-Hat", "Klick-Hat",
                           "Offene Hat", "Berlin Open Hat", "Detroit Open Hat", "Disco-Hat", "Shaker",
                           "Ride", "Berlin Ride", "Detroit Ride", "Break-Ride", "Crash"]),
        ("Percussion", ["Tom", "Klopfer", "Conga", "Holzklick", "Dub-Perc", "Cowbell", "Tokyo Cowbell", "Rost-Perc", "Metall", "Glas", "Chrom-Ping",
                        "Spielzeug-Glocke", "Blip"]),
        ("Klicks & Glitch", ["Click", "Mikroklick", "Knister", "Tropfen", "Zahnrad", "Knirsch", "Zap", "Noise",
                             "Blase", "Bonbon-Blip", "Bleep", "Knack", "Stahlfeder"]),
    ])

    /// Dieselben Klänge noch einmal nach Stadt sortiert
    public static let kits = PresetCategory.kits([
        ("Berlin", berlin), ("London", london), ("Glasgow", glasgow),
        ("Tokyo", tokyo), ("Köln", cologne), ("Detroit", detroit),
    ])

    public static func named(_ name: String) -> VoicePreset {
        everything.first { $0.name == name } ?? all[0]
    }

    static let defaultKit: [VoicePreset] = ["Kick", "Snare", "Hat", "Click", "Metall", "Zap", "Blip", "Noise"].map(named)
}

/// Ein Satz FM-Drums mit Startgroove: wird als eigene Gruppe angelegt.
public struct DrumKit: Identifiable, Sendable {
    public struct Hit: Sendable {
        public let step: Int, velocity: Int, probability: Int, ratchet: Int, pitch: Int
        public init(_ step: Int, _ velocity: Int = 0xC0, chance probability: Int = 0, ratchet: Int = 1, pitch: Int = 0) {
            self.step = step
            self.pitch = pitch
            self.velocity = velocity
            self.probability = probability
            self.ratchet = ratchet
        }
    }

    public struct Part: Sendable {
        public let preset: String
        public let hits: [Hit]
        /// Klangquelle: FM-Drum (Standard) oder Poly-Synth (Preset-Name aus `PolyPreset`)
        public let generator: Generator
        public init(_ preset: String, _ hits: [Hit], generator: Generator = .fm) {
            self.preset = preset
            self.hits = hits
            self.generator = generator
        }

        public var pattern: TrackPattern {
            var p = TrackPattern(length: 16)
            for h in hits where (0..<16).contains(h.step) {
                p.cells[h.step] = Cell(velocity: h.velocity, pitch: h.pitch, probability: h.probability, ratchet: h.ratchet)
            }
            return p
        }
    }

    public let name: String
    /// Stil fürs Menü, z. B. „Drum & Bass“
    public var style = ""
    /// Passendes Tempo (wird nur angezeigt – das Projekttempo bleibt)
    public var bpm = 130
    public let parts: [Part]
    public var id: String { name }

    public static let berlin = DrumKit(name: "Berlin", style: "Underground-Techno", bpm: 132, parts: [
        Part("Berlin Kick", [0, 4, 8, 12].map { Hit($0, 0xE8) }),
        Part("Rumble", [3, 7, 11, 15].map { Hit($0, 0x60) } + [Hit(14, 0x40, chance: 40)]),
        Part("Berlin Snare", [Hit(12, 0xB0), Hit(15, 0x50, chance: 25)]),
        Part("Kellerclap", [Hit(4, 0xC0), Hit(12, 0xC0)]),
        Part("Berlin Hat", [2, 6, 10, 14].map { Hit($0, 0xC0) } + [1, 5, 9, 13].map { Hit($0, 0x50, chance: 45) }),
        Part("Berlin Open Hat", [Hit(6, 0x90, chance: 30), Hit(14, 0xA0)]),
        Part("Rim", [Hit(3, 0x80, chance: 50), Hit(7, 0x70), Hit(13, 0x80, chance: 60)]),
        Part("Rost-Perc", [Hit(10, 0x90, chance: 35), Hit(11, 0x60, chance: 20)]),
    ])

    /// Two-Step-Break: Kick auf 1 und der „Und“ der 3, Snare auf 2 und 4, Ghost-Notes, Ride in Achteln
    public static let london = DrumKit(name: "London", style: "Drum & Bass", bpm: 174, parts: [
        Part("Jungle Kick", [Hit(0, 0xE8), Hit(10, 0xD0), Hit(11, 0x70, chance: 30)]),
        Part("Sub-Stoß", [Hit(0, 0xC0), Hit(10, 0xA0)]),
        Part("DnB Snare", [Hit(4, 0xE0), Hit(12, 0xE0)]),
        Part("Ghost Snare", [Hit(7, 0x60), Hit(9, 0x50, chance: 60), Hit(14, 0x58, chance: 50), Hit(15, 0x70)]),
        Part("Break Hat", [2, 6, 10, 14].map { Hit($0, 0xB0) } + [3, 11].map { Hit($0, 0x50, chance: 50) }),
        Part("Break-Ride", stride(from: 0, to: 16, by: 2).map { Hit($0, $0 % 4 == 0 ? 0x90 : 0x60) }),
        Part("Rimshot", [Hit(5, 0x70, chance: 35), Hit(13, 0x80, chance: 45)]),
    ])

    /// Halftime mit Trap-Rolls: Kick federt, Clap und Latex-Snare auf 3, Hats als 16tel mit Ratchet-Wirbeln
    public static let glasgow = DrumKit(name: "Glasgow", style: "Hyperpop", bpm: 150, parts: [
        Part("Gummi-Kick", [Hit(0, 0xE8), Hit(7, 0xB0, chance: 50), Hit(10, 0xD0)]),
        Part("Latex-Snare", [Hit(8, 0xE0), Hit(15, 0x70, chance: 40)]),
        Part("Glitzer-Clap", [Hit(8, 0xD0)]),
        Part("Trap-Hat", stride(from: 0, to: 16, by: 2).map { Hit($0, 0xA0) }
             + [Hit(7, 0x80, ratchet: 3), Hit(13, 0x80, ratchet: 4), Hit(15, 0x70, chance: 50, ratchet: 6)]),
        Part("Blase", [Hit(3, 0x90, chance: 60), Hit(11, 0xA0)]),
        Part("Chrom-Ping", [Hit(0, 0x90), Hit(6, 0x70, chance: 40), Hit(14, 0x80)]),
        Part("Stahlfeder", [Hit(12, 0xB0, chance: 50)]),
    ])

    /// Four-to-the-floor mit Bossa-Rim (Clave), offenen Disco-Hats, Glöckchen und Blips
    public static let tokyo = DrumKit(name: "Tokyo", style: "Shibuya-kei / Kawaii-Pop", bpm: 128, parts: [
        Part("Tokyo Kick", [0, 4, 8, 12].map { Hit($0, 0xE0) }),
        Part("Pop-Clap", [Hit(4, 0xC8), Hit(12, 0xC8)]),
        Part("Disco-Hat", [2, 6, 10, 14].map { Hit($0, 0xB0) }),
        Part("Bossa-Rim", [0, 3, 6, 10, 13].map { Hit($0, 0xA0) }),
        Part("Conga", [Hit(5, 0x90), Hit(9, 0x80, chance: 60), Hit(11, 0xA0), Hit(15, 0x70, chance: 40)]),
        Part("Spielzeug-Glocke", [Hit(0, 0x90), Hit(7, 0x80), Hit(11, 0x70, chance: 50)]),
        Part("Bonbon-Blip", [Hit(14, 0x90), Hit(15, 0x80, chance: 60, ratchet: 2)]),
        Part("Tokyo Cowbell", [Hit(3, 0x80, chance: 40), Hit(11, 0x90, chance: 30)]),
    ])

    /// Minimal: alles knapp und klickig, Lücken sind Teil des Grooves; Dub-Perc und Bleep gern ins Delay
    public static let cologne = DrumKit(name: "Köln", style: "Minimal", bpm: 124, parts: [
        Part("Köln Kick", [0, 4, 8, 12].map { Hit($0, 0xD8) }),
        Part("Mikro-Snare", [Hit(4, 0x90), Hit(12, 0xA0), Hit(15, 0x40, chance: 35)]),
        Part("Klick-Hat", [2, 6, 10, 14].map { Hit($0, 0xB0) } + [Hit(7, 0x50, chance: 40), Hit(13, 0x50, chance: 40)]),
        Part("Holzklick", [Hit(3, 0x90), Hit(7, 0x60, chance: 50), Hit(10, 0x80), Hit(14, 0x60, chance: 40)]),
        Part("Dub-Perc", [Hit(6, 0x90), Hit(13, 0x70, chance: 60)]),
        Part("Bleep", [Hit(11, 0x80, chance: 50)]),
        Part("Knack", [1, 5, 9].map { Hit($0, 0x70, chance: 30) } + [Hit(15, 0x60, ratchet: 2)]),
        Part("Klopfer", [Hit(7, 0x80), Hit(15, 0x70, chance: 50)]),
    ])

    /// Techno aus Detroit: Four-to-the-floor, 16tel-Hats mit Akzent, offene Hats, Ride – dazu Moll-7-Stabs
    public static let detroit = DrumKit(name: "Detroit", style: "Techno mit Stabs", bpm: 130, parts: [
        Part("Detroit Kick", [0, 4, 8, 12].map { Hit($0, 0xE0) }),
        Part("Detroit Clap", [Hit(4, 0xC0), Hit(12, 0xC0)]),
        Part("Detroit Snare", [Hit(12, 0x90), Hit(15, 0x60, chance: 35)]),
        Part("Detroit Hat", (0..<16).map { Hit($0, $0 % 4 == 2 ? 0xC0 : 0x60) }),
        Part("Detroit Open Hat", [Hit(6, 0x80, chance: 30), Hit(14, 0xA0)]),
        Part("Detroit Ride", [0, 4, 8, 12].map { Hit($0, 0x70) }),
        Part("Detroit-Stab", [Hit(3, 0xC0), Hit(6, 0xA0), Hit(10, 0xC0, pitch: 3), Hit(13, 0x90, chance: 50, pitch: -2)],
             generator: .poly),
    ])

    public static let all: [DrumKit] = [berlin, london, glasgow, tokyo, cologne, detroit]
}

/// Startklänge für den Bass-Synth, in echten Einheiten angegeben.
public struct BassPreset: NamedPreset {
    public let name: String
    public let values: [Float]
    public var id: String { name }

    init(_ name: String, wave: Float = 0, sub: Float = 0, detune cents: Float = 0,
         cutoff hz: Float, reso: Float, env octaves: Float, envMs: Float, accent: Float = 0.5,
         attackMs: Float = 3, decayMs: Float = 300, sustain: Float = 0.6, releaseMs: Float = 60,
         rows: Float? = 1, glideMs: Float = 0, octave: Int = 0,
         soft: Float = 0, vibrato: Float = 0, vibratoHz: Float = 5.5, vibratoDelayMs: Float = 0, wobble: Float = 0,
         waves: Float = 0, waveRows: Float = 8) {
        self.name = name
        var v = BassParam.defaults
        func set(_ p: BassParam, _ x: Float) { v[p.rawValue] = x.clamped(to: 0...1) }
        set(.wave, wave)
        set(.sub, sub)
        set(.detune, sqrt(max(cents, 0) / 40))
        set(.cutoff, log(hz / 30) / log(400))
        set(.reso, reso)
        set(.envAmount, octaves / 6)
        set(.envDecay, log(max(envMs, 10) / 10) / log(200))
        set(.accent, accent)
        set(.attack, log(max(attackMs, 1)) / log(1000))
        set(.decay, log(max(decayMs, 10) / 10) / log(300))
        set(.sustain, sustain)
        set(.release, log(max(releaseMs, 5) / 5) / log(400))
        set(.length, rows.map { log(max($0, 0.25) / 0.25) / log(64) } ?? 1)
        set(.glide, glideMs > 0 ? log(max(glideMs, 5) / 5) / log(100) : 0)
        set(.octave, (Float(octave + 2) + 0.5) / 5)
        set(.shape, soft)
        set(.vibDepth, sqrt(max(vibrato, 0) / 2))
        set(.vibRate, log(max(vibratoHz, 0.5) / 0.5) / log(24))
        set(.vibDelay, vibratoDelayMs / 2000)
        set(.wobble, wobble)
        set(.waves, waves / 4)
        let table: [Float] = [32, 16, 12, 8, 6, 4, 3, 2, 1]
        let i = table.firstIndex(of: waveRows) ?? 3
        set(.wavesRate, (Float(i) + 0.5) / Float(table.count))
        values = v
    }

    public static let all: [BassPreset] = [
        BassPreset("Acid", cutoff: 280, reso: 0.82, env: 3.5, envMs: 180, accent: 0.85,
                   attackMs: 2, decayMs: 250, sustain: 0.5, releaseMs: 40, rows: 1, glideMs: 60),
        BassPreset("Sub-Bass", wave: 0.6, sub: 0.8, cutoff: 180, reso: 0.1, env: 0.5, envMs: 100, accent: 0.3,
                   decayMs: 1000, sustain: 0.9, releaseMs: 120, rows: 2),
        BassPreset("Pluck", wave: 0.3, sub: 0.2, cutoff: 500, reso: 0.35, env: 4, envMs: 80, accent: 0.6,
                   attackMs: 1, decayMs: 180, sustain: 0, releaseMs: 100, rows: 0.5),
        BassPreset("Reese", sub: 0.4, detune: 25, cutoff: 600, reso: 0.3, env: 1, envMs: 600, accent: 0.3,
                   attackMs: 10, decayMs: 1000, sustain: 0.8, releaseMs: 200, rows: nil, glideMs: 80),
        BassPreset("Pad", wave: 0.2, detune: 18, cutoff: 900, reso: 0.2, env: 1.5, envMs: 1500, accent: 0.2,
                   attackMs: 600, decayMs: 2000, sustain: 0.8, releaseMs: 1500, rows: nil, octave: 1),
        BassPreset("Lead", wave: 0.7, detune: 8, cutoff: 1400, reso: 0.45, env: 2, envMs: 300,
                   attackMs: 5, decayMs: 400, sustain: 0.7, releaseMs: 150, rows: 2, glideMs: 40, octave: 1),
        // Reiner Sinus, langes Gleiten, spät einsetzendes Vibrato – Noten halten und überlappen lassen
        BassPreset("Theremin", sub: 0, cutoff: 9000, reso: 0, env: 0, envMs: 100, accent: 0.2,
                   attackMs: 90, decayMs: 1000, sustain: 1, releaseMs: 400, rows: nil, glideMs: 260, octave: 1,
                   soft: 1, vibrato: 0.35, vibratoHz: 5.8, vibratoDelayMs: 350),
        // Oszillator-Melodie im Stil der frühen Radiophonic-Sci-Fi-Musik: weich, gleitend, Band-Leiern
        // Drum & Bass: zwei verstimmte Sägen, die gegeneinander schweben, darunter viel Sub
        BassPreset("Reese DnB", sub: 0.6, detune: 32, cutoff: 420, reso: 0.25, env: 0.6, envMs: 800, accent: 0.2,
                   attackMs: 8, decayMs: 2000, sustain: 1, releaseMs: 250, rows: nil, glideMs: 60, octave: -1),
        BassPreset("Neuro", wave: 0.8, sub: 0.3, detune: 22, cutoff: 260, reso: 0.6, env: 1.5, envMs: 250, accent: 0.5,
                   attackMs: 4, decayMs: 1500, sustain: 0.9, releaseMs: 120, rows: nil, octave: -1,
                   waves: 3, waveRows: 2),
        // Wellen: das Filter öffnet und schließt sich im Takt
        BassPreset("Wobble", wave: 0.5, sub: 0.5, detune: 12, cutoff: 140, reso: 0.5, env: 0, envMs: 100, accent: 0.2,
                   attackMs: 5, decayMs: 2000, sustain: 1, releaseMs: 150, rows: nil, octave: -1,
                   waves: 4, waveRows: 4),
        BassPreset("Sub-Welle", sub: 0.9, cutoff: 90, reso: 0.1, env: 0, envMs: 100, accent: 0.2,
                   attackMs: 10, decayMs: 2000, sustain: 1, releaseMs: 200, rows: nil, octave: -1,
                   soft: 0.6, waves: 2.2, waveRows: 8),
        BassPreset("Sci-Fi-Melodie", sub: 0, cutoff: 3500, reso: 0.15, env: 1, envMs: 400, accent: 0.4,
                   attackMs: 25, decayMs: 800, sustain: 0.85, releaseMs: 250, rows: nil, glideMs: 110, octave: 1,
                   soft: 0.7, vibrato: 0.25, vibratoHz: 6.2, vibratoDelayMs: 200, wobble: 0.35),
        // Galoppierender, gezupfter Bass (Achtel mit Vorschlag) mit Band-Charakter
        BassPreset("Sci-Fi-Bass", sub: 0.35, cutoff: 700, reso: 0.25, env: 2.5, envMs: 140, accent: 0.7,
                   attackMs: 2, decayMs: 260, sustain: 0.15, releaseMs: 90, rows: 1,
                   soft: 0.5, wobble: 0.25),
    ]
}

extension BassPreset {
    /// Kit-Klänge (je Kit 2–3)
    public static let kits = PresetCategory.kits([
        ("Berlin", [
            // dunkles, langes Grollen unter der Kick – Hall davor macht daraus Rumble
            BassPreset("Berlin Grollen", sub: 0.85, cutoff: 130, reso: 0.15, env: 0.4, envMs: 200, accent: 0.3,
                       attackMs: 4, decayMs: 900, sustain: 0.5, releaseMs: 180, rows: 2, octave: -1, soft: 0.7),
            BassPreset("Berlin Acid", cutoff: 210, reso: 0.78, env: 3, envMs: 160, accent: 0.9,
                       attackMs: 1, decayMs: 220, sustain: 0.35, releaseMs: 40, rows: 1, glideMs: 50, octave: -1),
        ]),
        ("London", [
            BassPreset("London Reese", sub: 0.7, detune: 38, cutoff: 380, reso: 0.3, env: 0.5, envMs: 900, accent: 0.2,
                       attackMs: 6, decayMs: 2000, sustain: 1, releaseMs: 220, rows: nil, glideMs: 70, octave: -1,
                       waves: 1.2, waveRows: 16),
            // Jungle-Sub: runder Sinus, der nach unten gleitet
            BassPreset("London Jungle-Sub", sub: 1, cutoff: 600, reso: 0, env: 0, envMs: 100, accent: 0.4,
                       attackMs: 2, decayMs: 600, sustain: 0.3, releaseMs: 150, rows: 2, glideMs: 120, octave: -1, soft: 1),
            BassPreset("London Growl", wave: 0.9, sub: 0.4, detune: 18, cutoff: 320, reso: 0.65, env: 2, envMs: 200,
                       accent: 0.6, attackMs: 3, decayMs: 1200, sustain: 0.8, releaseMs: 100, rows: nil, octave: -1,
                       waves: 3.5, waveRows: 3),
        ]),
        ("Glasgow", [
            // 808-Bass: Sinus mit Gleiten, wie ihn Hyperpop gern übersteuert
            BassPreset("Glasgow 808", sub: 1, cutoff: 2500, reso: 0, env: 0.5, envMs: 60, accent: 0.6,
                       attackMs: 1, decayMs: 800, sustain: 0.2, releaseMs: 200, rows: 4, glideMs: 90, octave: -1, soft: 1),
            BassPreset("Glasgow Säge-Lead", wave: 0.1, detune: 16, cutoff: 6000, reso: 0.2, env: 1, envMs: 150,
                       attackMs: 2, decayMs: 500, sustain: 0.85, releaseMs: 100, rows: nil, glideMs: 45, octave: 1,
                       vibrato: 0.3, vibratoHz: 7, vibratoDelayMs: 120),
            BassPreset("Glasgow Gummi", wave: 0.8, sub: 0.5, cutoff: 450, reso: 0.7, env: 4.5, envMs: 90, accent: 0.8,
                       attackMs: 1, decayMs: 180, sustain: 0, releaseMs: 60, rows: 0.5, glideMs: 30),
        ]),
        ("Tokyo", [
            // funkiger Synth-Bass im Shibuya-Stil: kurz, schnalzend
            BassPreset("Tokyo Funk-Bass", wave: 0.4, sub: 0.3, cutoff: 650, reso: 0.45, env: 3.5, envMs: 110, accent: 0.75,
                       attackMs: 1, decayMs: 200, sustain: 0.1, releaseMs: 70, rows: 0.5),
            // Rechteck ohne Filterbewegung – Videospiel-Bass
            BassPreset("Tokyo Chiptune", wave: 1, cutoff: 9000, reso: 0, env: 0, envMs: 100, accent: 0.3,
                       attackMs: 1, decayMs: 300, sustain: 0.8, releaseMs: 20, rows: 0.5),
            BassPreset("Tokyo Kirakira-Lead", wave: 0.6, detune: 6, cutoff: 5000, reso: 0.15, env: 0.5, envMs: 200,
                       attackMs: 3, decayMs: 400, sustain: 0.8, releaseMs: 120, rows: 1, glideMs: 25, octave: 1,
                       soft: 0.3, vibrato: 0.25, vibratoHz: 6.5, vibratoDelayMs: 80),
        ]),
        ("Köln", [
            // Minimal: kurzer, runder Tupfer
            BassPreset("Köln Mikro-Bass", sub: 0.6, cutoff: 380, reso: 0.2, env: 1.5, envMs: 60, accent: 0.5,
                       attackMs: 1, decayMs: 120, sustain: 0, releaseMs: 40, rows: 0.25, soft: 0.8),
            BassPreset("Köln Dub-Sub", sub: 0.9, cutoff: 160, reso: 0.1, env: 0.3, envMs: 300, accent: 0.2,
                       attackMs: 15, decayMs: 1500, sustain: 0.7, releaseMs: 300, rows: 2, octave: -1,
                       soft: 0.9, waves: 0.8, waveRows: 16),
        ]),
        ("Detroit", [
            BassPreset("Detroit Synth-Bass", wave: 0.6, sub: 0.4, cutoff: 550, reso: 0.35, env: 2, envMs: 220, accent: 0.6,
                       attackMs: 2, decayMs: 350, sustain: 0.4, releaseMs: 80, rows: 1, octave: -1),
            // Streicher-Lead der frühen Detroit-Platten: verstimmt, weich einsetzend
            BassPreset("Detroit Strings-Lead", wave: 0.1, detune: 14, cutoff: 2200, reso: 0.15, env: 0.8, envMs: 800,
                       attackMs: 180, decayMs: 1500, sustain: 0.85, releaseMs: 700, rows: nil, octave: 1,
                       vibrato: 0.15, vibratoHz: 5, vibratoDelayMs: 300),
        ]),
    ])

    public static let everything: [BassPreset] = all + kits.flatMap(\.presets)

    public static let categories = PresetCategory.sort(all, [
        ("Bässe", ["Sub-Bass", "Sub-Welle", "Acid", "Pluck", "Sci-Fi-Bass"]),
        ("Reese & DnB", ["Reese", "Reese DnB", "Neuro", "Wobble"]),
        ("Leads & Flächen", ["Lead", "Theremin", "Sci-Fi-Melodie", "Pad"]),
    ])
}

/// Startklänge für den Poly-Synth.
public struct PolyPreset: NamedPreset {
    public let name: String
    public let values: [Float]
    public var id: String { name }

    init(_ name: String, saws: Int = 5, detune cents: Float = 18, width: Float = 0.7, wave: Float = 0,
         cutoff hz: Float, reso: Float = 0.15, env octaves: Float = 1.5, envMs: Float = 400,
         attackMs: Float = 10, decayMs: Float = 500, sustain: Float = 0.75, releaseMs: Float = 400,
         chord: Int = 3, voicing: Int = 1, rows: Float? = nil, octave: Int = 0, strumMs: Float = 0, drift: Float = 0) {
        self.name = name
        var v = PolyParam.defaults
        func set(_ p: PolyParam, _ x: Float) { v[p.rawValue] = x.clamped(to: 0...1) }
        set(.saws, (Float(saws - 1) + 0.5) / 7)
        set(.detune, sqrt(max(cents, 0) / 60))
        set(.width, width)
        set(.wave, wave)
        set(.cutoff, log(hz / 40) / log(400))
        set(.reso, reso)
        set(.envAmount, octaves / 6)
        set(.envDecay, log(max(envMs, 10) / 10) / log(400))
        set(.attack, log(max(attackMs, 1)) / log(3000))
        set(.decay, log(max(decayMs, 10) / 10) / log(500))
        set(.sustain, sustain)
        set(.release, log(max(releaseMs, 10) / 10) / log(600))
        set(.chord, PolyParam.chordValue(chord))
        set(.voicing, (Float(voicing) + 0.5) / 3)
        set(.length, rows.map { log(max($0, 0.25) / 0.25) / log(256) } ?? 1)
        set(.octave, (Float(octave + 2) + 0.5) / 5)
        set(.strum, sqrt(max(strumMs, 0) / 120))
        set(.drift, drift)
        values = v
    }

    public static let all: [PolyPreset] = [
        // Hyperpop: grell, breit, viele Oszillatoren
        PolyPreset("Supersaw", saws: 7, detune: 28, width: 1, cutoff: 9000, reso: 0.1, env: 0.5, envMs: 300,
                   attackMs: 5, decayMs: 800, sustain: 0.85, releaseMs: 250, chord: 3, voicing: 1),
        // Flume-artige Akkorde: weich, verstimmt, mit Filterbewegung – gut mit der Pumpe
        PolyPreset("Breit-Akkord", saws: 5, detune: 22, cutoff: 1200, reso: 0.25, env: 2.5, envMs: 700,
                   attackMs: 15, decayMs: 1200, sustain: 0.6, releaseMs: 500, chord: 8, voicing: 2, drift: 0.3),
        PolyPreset("Fläche", saws: 4, detune: 14, width: 0.9, wave: 0.2, cutoff: 1800, env: 0.8, envMs: 2000,
                   attackMs: 900, decayMs: 3000, sustain: 0.85, releaseMs: 2500, chord: 9, voicing: 2, octave: 1, drift: 0.5),
        PolyPreset("Stab", saws: 3, detune: 10, cutoff: 700, reso: 0.35, env: 4, envMs: 160,
                   attackMs: 2, decayMs: 200, sustain: 0, releaseMs: 150, chord: 4, voicing: 0, rows: 1),
        PolyPreset("Glas", saws: 2, detune: 6, width: 0.5, wave: 0.6, cutoff: 5000, reso: 0.3, env: 1, envMs: 900,
                   attackMs: 4, decayMs: 1500, sustain: 0.3, releaseMs: 1800, chord: 11, voicing: 2, octave: 1, strumMs: 35),
        PolyPreset("Hyperpop-Lead", saws: 7, detune: 35, width: 0.8, wave: 0.3, cutoff: 6000, reso: 0.2, env: 1.5,
                   envMs: 250, attackMs: 3, decayMs: 400, sustain: 0.8, releaseMs: 120, chord: 1, voicing: 0, octave: 1),
    ]
}

extension PolyPreset {
    /// Kit-Klänge (je Kit 2–3) (Akkord: 3 Dur, 4 Moll, 5 Sus2, 7 Dur 7, 8 Moll 7, 9 Maj 7, 10 Moll 9, 11 Add 9)
    public static let kits = PresetCategory.kits([
        ("Berlin", [
            // Dub-Techno-Akkord: dumpf und kurz – erst mit Delay und Hall wird er zur Wolke
            PolyPreset("Berlin Dub-Akkord", saws: 3, detune: 10, cutoff: 650, reso: 0.3, env: 2, envMs: 150,
                       attackMs: 2, decayMs: 300, sustain: 0, releaseMs: 300, chord: 8, voicing: 1, rows: 1),
            PolyPreset("Berlin Nebel", saws: 4, detune: 20, width: 1, cutoff: 800, reso: 0.2, env: 0.6, envMs: 3000,
                       attackMs: 1500, decayMs: 3000, sustain: 0.8, releaseMs: 3000, chord: 10, voicing: 2, drift: 0.6),
        ]),
        ("London", [
            // Rave-Stab der frühen Jungle-Platten
            PolyPreset("London Rave-Stab", saws: 6, detune: 26, cutoff: 2600, reso: 0.25, env: 3, envMs: 140,
                       attackMs: 1, decayMs: 260, sustain: 0, releaseMs: 200, chord: 4, voicing: 1, rows: 1, octave: 1),
            PolyPreset("London Liquid-Fläche", saws: 4, detune: 16, width: 0.9, wave: 0.15, cutoff: 2200, env: 1,
                       envMs: 1200, attackMs: 400, decayMs: 2000, sustain: 0.75, releaseMs: 1500, chord: 9, voicing: 2,
                       drift: 0.3),
        ]),
        ("Glasgow", [
            PolyPreset("Glasgow Glitzer", saws: 7, detune: 40, width: 1, cutoff: 11000, reso: 0.1, env: 0.3, envMs: 300,
                       attackMs: 3, decayMs: 600, sustain: 0.9, releaseMs: 200, chord: 11, voicing: 2, octave: 1),
            PolyPreset("Glasgow Zucker-Pluck", saws: 4, detune: 12, wave: 0.5, cutoff: 3800, reso: 0.3, env: 3,
                       envMs: 110, attackMs: 1, decayMs: 220, sustain: 0, releaseMs: 180, chord: 3, voicing: 1,
                       rows: 0.5, octave: 1),
        ]),
        ("Tokyo", [
            // Shibuya-Kei: weiche Maj-7-Akkorde wie ein E-Piano, leicht angeschlagen
            PolyPreset("Tokyo Shibuya-Keys", saws: 2, detune: 5, width: 0.5, wave: 0.7, cutoff: 3200, reso: 0.15,
                       env: 1.5, envMs: 500, attackMs: 2, decayMs: 900, sustain: 0.2, releaseMs: 600, chord: 9,
                       voicing: 1, strumMs: 18),
            PolyPreset("Tokyo Bonbon", saws: 5, detune: 20, width: 0.8, wave: 0.4, cutoff: 6000, reso: 0.2, env: 1,
                       envMs: 200, attackMs: 2, decayMs: 300, sustain: 0.5, releaseMs: 150, chord: 3, voicing: 2,
                       rows: 1, octave: 1),
            PolyPreset("Tokyo Spieluhr", saws: 1, detune: 0, width: 0.3, wave: 0.9, cutoff: 7000, reso: 0.1, env: 0.5,
                       envMs: 300, attackMs: 1, decayMs: 700, sustain: 0, releaseMs: 900, chord: 11, voicing: 2,
                       octave: 2, strumMs: 60),
        ]),
        ("Köln", [
            PolyPreset("Köln Mikro-Akkord", saws: 2, detune: 6, cutoff: 1500, reso: 0.45, env: 2.5, envMs: 70,
                       attackMs: 1, decayMs: 120, sustain: 0, releaseMs: 120, chord: 5, voicing: 0, rows: 0.5),
            PolyPreset("Köln Schimmer", saws: 3, detune: 12, width: 0.9, wave: 0.3, cutoff: 700, reso: 0.25, env: 1,
                       envMs: 4000, attackMs: 2000, decayMs: 4000, sustain: 0.7, releaseMs: 3000, chord: 10, voicing: 2,
                       drift: 0.4),
        ]),
        ("Detroit", [
            // Moll-7-Stab: kurz, gefiltert, mit Hall/Delay dahinter – der klassische Detroit-Akkord
            PolyPreset("Detroit-Stab", saws: 4, detune: 14, cutoff: 900, reso: 0.3, env: 3, envMs: 180,
                       attackMs: 2, decayMs: 260, sustain: 0, releaseMs: 250, chord: 8, voicing: 1, rows: 1),
            PolyPreset("Detroit Streicher", saws: 6, detune: 18, width: 1, cutoff: 2400, reso: 0.1, env: 0.5,
                       envMs: 1500, attackMs: 700, decayMs: 2000, sustain: 0.9, releaseMs: 1800, chord: 10, voicing: 2,
                       drift: 0.35),
            PolyPreset("Detroit Morgengrauen", saws: 5, detune: 22, cutoff: 1100, reso: 0.35, env: 2, envMs: 2500,
                       attackMs: 300, decayMs: 3000, sustain: 0.6, releaseMs: 2000, chord: 9, voicing: 1, drift: 0.25),
        ]),
    ])

    public static let everything: [PolyPreset] = all + kits.flatMap(\.presets)

    public static let categories = PresetCategory.sort(all, [
        ("Akkorde & Stabs", ["Breit-Akkord", "Stab"]),
        ("Flächen", ["Fläche", "Glas"]),
        ("Hyperpop", ["Supersaw", "Hyperpop-Lead"]),
    ])
}

/// Blech-Klänge: Instrumente, Satz und Braaam
public struct BrassPreset: NamedPreset {
    public let name: String
    public let values: [Float]
    public var id: String { name }

    init(_ name: String, instrument: Int = 0, bright: Float = 0.55, dynamic: Float = 0.6, swellMs: Float = 60,
         decay seconds: Float? = nil, releaseMs: Float = 250, breath: Float = 0.15, lip: Float = 1.8,
         vibrato: Float = 12, growl: Float = 0, mute: Float = 0, players: Int = 1, spread: Float = 7,
         chord: Int = 0, octave: Int = 0, rows: Float? = nil, depth: Float = 0, dirt: Float = 0, open: Float = 0) {
        self.name = name
        var v = BrassParam.defaults
        func set(_ p: BrassParam, _ x: Float) { v[p.rawValue] = x.clamped(to: 0...1) }
        set(.instrument, (Float(instrument) + 0.5) / 4)
        set(.bright, bright)
        set(.dynamic, dynamic)
        set(.swell, log(max(swellMs, 5) / 5) / log(600))
        set(.decay, seconds.map { log(max($0, 0.2) / 0.2) / log(50) * 0.99 } ?? 1)
        set(.release, log(max(releaseMs, 20) / 20) / log(200))
        set(.breath, breath)
        set(.lip, lip / 6)
        set(.vibrato, vibrato / 50)
        set(.growl, growl)
        set(.mute, mute)
        set(.players, (Float(players - 1) + 0.5) / 8)
        set(.spread, spread / 25)
        set(.chord, PolyParam.chordValue(chord))
        set(.octave, (Float(octave + 2) + 0.5) / 5)
        set(.length, rows.map { log(max($0, 0.25) / 0.25) / log(256) } ?? 1)
        set(.depth, depth)
        set(.dirt, dirt)
        set(.open, open)
        values = v
    }

    public static let all: [BrassPreset] = [
        BrassPreset("Trompete", instrument: 0, bright: 0.6, octave: 1),
        BrassPreset("Gestopfte Trompete", instrument: 0, bright: 0.7, breath: 0.1, lip: 1, vibrato: 6, mute: 0.85, octave: 1),
        BrassPreset("Waldhorn", instrument: 1, bright: 0.45, dynamic: 0.7, swellMs: 120, releaseMs: 450, breath: 0.08,
                    lip: 1.2, vibrato: 6, players: 2, spread: 4),
        BrassPreset("Posaune", instrument: 2, bright: 0.55, swellMs: 80, releaseMs: 300, lip: 2.5, vibrato: 8),
        BrassPreset("Tuba", instrument: 3, bright: 0.45, swellMs: 70, releaseMs: 300, breath: 0.1, lip: 1.5, vibrato: 4,
                    octave: -1),
        BrassPreset("Blechsatz", instrument: 2, bright: 0.6, swellMs: 50, releaseMs: 350, breath: 0.12, lip: 1.5,
                    vibrato: 8, players: 4, spread: 9, chord: 3),
        BrassPreset("Fanfare", instrument: 0, bright: 0.75, dynamic: 0.5, swellMs: 15, releaseMs: 200, breath: 0.2,
                    lip: 2.5, vibrato: 0, players: 3, spread: 6, chord: 2, octave: 1, rows: 2),
        BrassPreset("Jazz-Growl", instrument: 0, bright: 0.65, swellMs: 40, breath: 0.2, lip: 3, vibrato: 20, growl: 0.6,
                    octave: 1),
        // Braaam: tiefer Blechsatz, Oktaven darunter, verzerrt, reißt auf und klingt aus
        BrassPreset("Braaam", instrument: 2, bright: 0.7, dynamic: 0.8, swellMs: 180, decay: 9, releaseMs: 1500,
                    breath: 0.2, lip: 1, vibrato: 0, growl: 0.15, players: 6, spread: 14, chord: 2, octave: -1,
                    depth: 0.75, dirt: 0.55, open: 0.6),
        BrassPreset("Tiefes Dröhnen", instrument: 3, bright: 0.5, dynamic: 0.7, swellMs: 900, releaseMs: 2500,
                    breath: 0.1, lip: 0.5, vibrato: 0, growl: 0.25, players: 8, spread: 18, chord: 1, octave: -1,
                    depth: 1, dirt: 0.4, open: 0.3),
        BrassPreset("Sci-Fi-Horn", instrument: 1, bright: 0.65, dynamic: 0.8, swellMs: 300, decay: 10, releaseMs: 2000,
                    breath: 0.05, lip: 4, vibrato: 0, players: 5, spread: 20, chord: 13, octave: -1,
                    depth: 0.5, dirt: 0.35, open: 0.8),
        BrassPreset("Riss", instrument: 0, bright: 0.85, dynamic: 0.9, swellMs: 10, decay: 3.5, releaseMs: 600,
                    breath: 0.35, lip: 2, vibrato: 0, growl: 0.35, players: 6, spread: 12, chord: 2, octave: -1,
                    depth: 0.6, dirt: 0.8, open: 1),
    ]

    /// Kit-Klänge (Instrument: 0 Trompete, 1 Horn, 2 Posaune, 3 Tuba)
    public static let kits = PresetCategory.kits([
        ("Berlin", [
            BrassPreset("Berlin Nebelhorn", instrument: 3, bright: 0.4, dynamic: 0.7, swellMs: 600, releaseMs: 1500,
                        breath: 0.25, lip: 0.6, vibrato: 0, players: 3, spread: 6, chord: 2, octave: -1,
                        depth: 0.6, dirt: 0.3, open: 0.2),
            BrassPreset("Berlin Industrie-Stoß", instrument: 2, bright: 0.7, dynamic: 0.85, swellMs: 10, decay: 1.5,
                        releaseMs: 400, breath: 0.2, lip: 1, vibrato: 0, growl: 0.3, players: 5, spread: 10, chord: 1,
                        octave: -1, rows: 1, depth: 0.4, dirt: 0.65, open: 0.8),
        ]),
        ("London", [
            // Ragga-Jungle-Bläserstoß
            BrassPreset("London Jungle-Horns", instrument: 0, bright: 0.75, dynamic: 0.7, swellMs: 12, releaseMs: 180,
                        breath: 0.15, lip: 2, vibrato: 0, players: 3, spread: 7, chord: 4, octave: 1, rows: 1),
            BrassPreset("London Dub-Posaune", instrument: 2, bright: 0.5, swellMs: 90, releaseMs: 500, breath: 0.2,
                        lip: 2.5, vibrato: 10, growl: 0.2),
        ]),
        ("Glasgow", [
            BrassPreset("Glasgow Hyper-Fanfare", instrument: 0, bright: 0.95, dynamic: 0.6, swellMs: 8, releaseMs: 150,
                        breath: 0.1, lip: 1, vibrato: 0, players: 4, spread: 12, chord: 3, octave: 1, rows: 1,
                        dirt: 0.35, open: 1),
            BrassPreset("Glasgow Quietsch-Trompete", instrument: 0, bright: 0.85, swellMs: 20, breath: 0.1, lip: 4.5,
                        vibrato: 28, mute: 0.5, octave: 2),
        ]),
        ("Tokyo", [
            // Shibuya-Kei-Bläsersatz: hell, jazzig, Maj 7
            BrassPreset("Tokyo Shibuya-Satz", instrument: 0, bright: 0.7, dynamic: 0.55, swellMs: 15, releaseMs: 220,
                        breath: 0.12, lip: 1.5, vibrato: 6, players: 4, spread: 6, chord: 9, octave: 1, rows: 1),
            BrassPreset("Tokyo Gestopft-Pop", instrument: 0, bright: 0.65, swellMs: 25, breath: 0.08, lip: 1.2,
                        vibrato: 5, mute: 0.9, octave: 1, rows: 0.5),
        ]),
        ("Köln", [
            BrassPreset("Köln Gedämpft", instrument: 1, bright: 0.35, dynamic: 0.35, swellMs: 40, decay: 1,
                        releaseMs: 200, breath: 0.15, lip: 0.8, vibrato: 0, mute: 0.7, rows: 0.5),
            BrassPreset("Köln Hauch", instrument: 1, bright: 0.3, dynamic: 0.3, swellMs: 350, releaseMs: 900,
                        breath: 0.55, lip: 0.5, vibrato: 0, players: 2, spread: 5),
        ]),
        ("Detroit", [
            BrassPreset("Detroit Hornstoß", instrument: 2, bright: 0.6, dynamic: 0.7, swellMs: 10, decay: 1.2,
                        releaseMs: 300, breath: 0.1, lip: 1.2, vibrato: 0, players: 4, spread: 8, chord: 8, rows: 1,
                        dirt: 0.2),
            BrassPreset("Detroit Sonnenaufgang", instrument: 1, bright: 0.5, dynamic: 0.65, swellMs: 800,
                        releaseMs: 2000, breath: 0.08, lip: 0.8, vibrato: 4, players: 5, spread: 12, chord: 9,
                        depth: 0.3, open: 0.4),
        ]),
    ])

    public static let everything: [BrassPreset] = all + kits.flatMap(\.presets)

    public static let categories = PresetCategory.sort(all, [
        ("Solo-Instrumente", ["Trompete", "Gestopfte Trompete", "Jazz-Growl", "Waldhorn", "Posaune", "Tuba"]),
        ("Satz", ["Blechsatz", "Fanfare"]),
        ("Braaam & Kino", ["Braaam", "Tiefes Dröhnen", "Sci-Fi-Horn", "Riss"]),
    ])
}

extension Project {
    /// Startprojekt, das Polymetrik, Ratchets, Wahrscheinlichkeit und Micro-Timing vorführt.
    public static func demo() -> Project {
        func pattern(_ length: Int, _ hits: [(Int, Cell)]) -> TrackPattern {
            var p = TrackPattern(length: length)
            for (row, cell) in hits { p.cells[row] = cell }
            return p
        }
        func c(_ v: Int = 0xC0, p: Int = 0, prob: Int = 0, r: Int = 1, o: Int = 0) -> Cell {
            Cell(velocity: v, pitch: p, probability: prob, ratchet: r, offset: o)
        }
        let patterns: [TrackPattern] = [
            pattern(16, [(0, c(0xE0)), (6, c(0xA0)), (10, c(0xC0)), (13, c(0x90, prob: 45))]),
            pattern(16, [(4, c(0xD0)), (12, c(0xD0)), (15, c(0x70, prob: 40, r: 3))]),
            pattern(7, [(0, c(0xB0)), (2, c(0x60, o: 3)), (3, c(0x90)), (5, c(0x70, r: 2, o: -2))]),
            pattern(5, [(0, c(0xC0, p: 12)), (3, c(0x80, p: 7, prob: 70))]),
            pattern(11, [(0, c(0x90)), (4, c(0x70, p: 7, prob: 60)), (7, c(0x80, p: -5))]),
            pattern(9, [(5, c(0x90, prob: 30, r: 4))]),
            pattern(13, [(0, c(0x90)), (3, c(0x70, p: 3)), (5, c(0x80, p: 7)), (8, c(0x60, p: 12, prob: 50)), (10, c(0x70, p: -2))]),
            pattern(32, [(28, c(0x80, prob: 50, r: 8))]),
        ]
        return Project(bpm: 132, swing: 0.1, patterns: patterns,
                       voices: VoicePreset.defaultKit.map(Voice.init(preset:)),
                       graph: Graph.standard(sends: VoicePreset.defaultKit.map(\.send), stutterChance: 0.15))
    }
}
