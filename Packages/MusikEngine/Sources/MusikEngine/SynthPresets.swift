import Foundation

// Presets der neuen Generatoren. Werte in echten Einheiten: Sekunden, Hz, Cent, Halbtöne;
// Auswahlen als Index (Quelle: 0 Sample, 1 Fläche, 2 Glocken, 3 Rauschen, 4 Vokal), Oktave -2…2,
// Akkord wie beim Poly-Synth (3 Dur, 4 Moll, 8 Moll 7, 9 Maj 7, 10 Moll 9, 11 Add 9), Notenlänge in 16teln.

private let hold = Float.infinity

extension SynthPreset {
    /// Rubriken je Generator
    public static func categories(_ g: Generator) -> [PresetCategory<SynthPreset>] {
        (library[g]?.categories ?? []).map { PresetCategory(name: $0.0, presets: $0.1) }
    }

    /// Je Kit zwei passende Klänge
    public static func kits(_ g: Generator) -> [PresetCategory<SynthPreset>] {
        PresetCategory.kits(library[g]?.kits ?? [])
    }

    public static let everything: [SynthPreset] = library.values.flatMap { lib in
        lib.categories.flatMap(\.1) + lib.kits.flatMap(\.1)
    }

    typealias Library = (categories: [(String, [SynthPreset])], kits: [(String, [SynthPreset])])

    static let library: [Generator: Library] = [
        .wave: wave, .phys: phys, .grain: grain, .sampler: sampler, .drone: drone, .chip: chip, .strings: strings, .robo: robo,
    ]

    // MARK: Wavetable (Tabellen: 0 Analog, 1 Vokal, 2 Digital, 3 Glas, 4 Puls, 5 Chaos)

    static let wave: Library = (categories: [
        ("Bässe", [
            SynthPreset("Wave-Bass", .wave, ["table": 0, "position": 0.55, "unison": 1, "cutoff": 900, "reso": 0.3,
                "filterEnv": 2.5, "envDecay": 0.25, "attack": 0.002, "decay": 0.4, "sustain": 0.5, "release": 0.08,
                "octave": -1, "length": 1]),
            SynthPreset("Formant-Bass", .wave, ["table": 1, "position": 0.2, "envAmount": 0.5, "envDecay": 0.3,
                "unison": 2, "detune": 8, "cutoff": 2500, "octave": -1, "decay": 0.5, "sustain": 0.6, "length": 2]),
            SynthPreset("Digital-Growl", .wave, ["table": 2, "position": 0.3, "lfoRate": 4, "lfoDepth": 0.5,
                "warp": 0.4, "unison": 3, "detune": 15, "cutoff": 3000, "reso": 0.3, "octave": -1, "sustain": 0.9,
                "length": hold]),
        ]),
        ("Leads", [
            SynthPreset("Wave-Lead", .wave, ["table": 0, "position": 0.7, "unison": 3, "detune": 12, "cutoff": 7000,
                "glide": 0.05, "octave": 1, "sustain": 0.8]),
            SynthPreset("Vokal-Lead", .wave, ["table": 1, "position": 0.1, "envAmount": 0.7, "envDecay": 0.6,
                "lfoRate": 5.5, "lfoDepth": 0.15, "unison": 2, "detune": 6, "octave": 1, "glide": 0.04]),
            SynthPreset("Hyperpop-Säge", .wave, ["table": 0, "position": 0.66, "unison": 7, "detune": 35, "crush": 0.25,
                "cutoff": 12000, "octave": 1]),
        ]),
        ("Flächen & Bewegung", [
            SynthPreset("Morph-Fläche", .wave, ["table": 3, "position": 0.2, "lfoRate": 0.15, "lfoDepth": 0.6,
                "unison": 5, "detune": 18, "cutoff": 5000, "attack": 1.2, "release": 2.5, "chord": 9, "length": hold]),
            SynthPreset("Chaos-Wolke", .wave, ["table": 5, "position": 0.5, "lfoRate": 0.3, "lfoDepth": 0.8,
                "unison": 4, "detune": 25, "cutoff": 3500, "reso": 0.25, "attack": 0.8, "release": 3, "chord": 10,
                "length": hold]),
            SynthPreset("PWM-Streicher", .wave, ["table": 4, "position": 0.4, "lfoRate": 0.5, "lfoDepth": 0.5,
                "unison": 4, "detune": 14, "cutoff": 4000, "attack": 0.4, "release": 1.5, "chord": 8, "length": hold]),
        ]),
    ], kits: [
        ("Berlin", [
            SynthPreset("Berlin Morph-Bass", .wave, ["table": 2, "position": 0.15, "envAmount": 0.35, "envDecay": 0.15,
                "cutoff": 500, "reso": 0.4, "filterEnv": 2, "octave": -1, "unison": 1, "decay": 0.3, "sustain": 0.2,
                "length": 1]),
            SynthPreset("Berlin Stahlfläche", .wave, ["table": 3, "position": 0.6, "lfoRate": 0.08, "lfoDepth": 0.5,
                "crush": 0.1, "cutoff": 1800, "attack": 2, "release": 3, "chord": 2, "octave": -1, "length": hold]),
        ]),
        ("London", [
            SynthPreset("London Neuro-Wave", .wave, ["table": 2, "position": 0.25, "lfoRate": 6, "lfoDepth": 0.6,
                "warp": 0.5, "unison": 3, "detune": 20, "cutoff": 2200, "reso": 0.45, "octave": -2, "sustain": 1,
                "length": hold]),
            SynthPreset("London Liquid-Lead", .wave, ["table": 1, "position": 0.3, "envAmount": 0.3, "lfoRate": 5,
                "lfoDepth": 0.1, "unison": 2, "detune": 6, "cutoff": 5000, "octave": 1, "glide": 0.06,
                "attack": 0.02, "release": 0.5]),
        ]),
        ("Glasgow", [
            SynthPreset("Glasgow Sirene", .wave, ["table": 0, "position": 0.66, "unison": 7, "detune": 40, "crush": 0.35,
                "cutoff": 14000, "glide": 0.12, "octave": 1, "sustain": 1]),
            SynthPreset("Glasgow Pitch-Bass", .wave, ["table": 4, "position": 0.7, "warp": 0.3, "crush": 0.2,
                "cutoff": 6000, "envAmount": -0.4, "envDecay": 0.2, "octave": -1, "decay": 0.3, "sustain": 0.6,
                "glide": 0.05]),
        ]),
        ("Tokyo", [
            SynthPreset("Tokyo Sparkle", .wave, ["table": 3, "position": 0.8, "envAmount": -0.5, "envDecay": 0.4,
                "unison": 2, "detune": 5, "cutoff": 9000, "decay": 0.6, "sustain": 0.2, "release": 0.8, "octave": 1,
                "length": 1]),
            SynthPreset("Tokyo Vokal-Pop", .wave, ["table": 1, "position": 0.5, "lfoRate": 3, "lfoDepth": 0.3,
                "unison": 3, "detune": 8, "chord": 3, "cutoff": 7000, "length": 2]),
        ]),
        ("Köln", [
            SynthPreset("Köln Tropfen", .wave, ["table": 0, "position": 0.1, "envAmount": 0.4, "envDecay": 0.05,
                "cutoff": 2500, "reso": 0.5, "filterEnv": 1.5, "decay": 0.12, "sustain": 0, "release": 0.1,
                "length": 0.5, "unison": 1]),
            SynthPreset("Köln Puls-Klick", .wave, ["table": 4, "position": 0.9, "cutoff": 4000, "decay": 0.05,
                "sustain": 0, "release": 0.05, "length": 0.25, "unison": 1, "octave": 1]),
        ]),
        ("Detroit", [
            SynthPreset("Detroit Wave-Stab", .wave, ["table": 0, "position": 0.6, "unison": 4, "detune": 12,
                "cutoff": 1400, "reso": 0.3, "filterEnv": 2.5, "envDecay": 0.2, "decay": 0.3, "sustain": 0,
                "release": 0.3, "chord": 8, "length": 1]),
            SynthPreset("Detroit Ferne Fläche", .wave, ["table": 1, "position": 0.4, "lfoRate": 0.2, "lfoDepth": 0.4,
                "unison": 5, "detune": 15, "cutoff": 2200, "attack": 1, "release": 2.5, "chord": 10, "length": hold]),
        ]),
    ])

    // MARK: Physik (Modelle: 0 Saite, 1 Glocke, 2 Marimba, 3 Holz, 4 Spieluhr, 5 Glas)

    static let phys: Library = (categories: [
        ("Saiten", [
            SynthPreset("Gezupft", .phys, ["model": 0, "hardness": 0.6, "decay": 2, "tone": 0.55, "body": 0.3]),
            SynthPreset("Harfe", .phys, ["model": 0, "hardness": 0.4, "decay": 4, "tone": 0.7, "position": 0.25,
                "body": 0.2, "strum": 40, "chord": 9]),
            SynthPreset("Sitar", .phys, ["model": 0, "hardness": 0.8, "decay": 3, "tone": 0.8, "inharm": 0.7,
                "detune": 6, "body": 0.4]),
            SynthPreset("Gestrichen", .phys, ["model": 0, "hardness": 0.2, "bow": 0.6, "decay": 6, "tone": 0.5,
                "body": 0.5, "release": 0.6, "length": hold]),
        ]),
        ("Mallets", [
            SynthPreset("Marimba", .phys, ["model": 2, "hardness": 0.5, "decay": 1.2, "tone": 0.4, "body": 0.3]),
            SynthPreset("Vibraphon", .phys, ["model": 2, "hardness": 0.4, "decay": 4, "tone": 0.65, "detune": 4,
                "width": 0.8]),
            SynthPreset("Holzblock", .phys, ["model": 3, "hardness": 0.8, "decay": 0.4, "tone": 0.5]),
        ]),
        ("Glocken & Glas", [
            SynthPreset("Kirchenglocke", .phys, ["model": 1, "hardness": 0.7, "decay": 8, "tone": 0.6, "octave": -1]),
            SynthPreset("Glasharfe", .phys, ["model": 5, "hardness": 0.3, "decay": 5, "tone": 0.8, "bow": 0.3,
                "width": 0.8]),
            SynthPreset("Spieluhr", .phys, ["model": 4, "hardness": 0.9, "decay": 2.5, "tone": 0.75, "octave": 1]),
        ]),
    ], kits: [
        ("Berlin", [
            SynthPreset("Berlin Rohrglocke", .phys, ["model": 1, "hardness": 0.9, "decay": 5, "tone": 0.45,
                "inharm": 0.5, "octave": -1]),
            SynthPreset("Berlin Stahlsaite", .phys, ["model": 0, "hardness": 0.95, "decay": 1.5, "tone": 0.9,
                "inharm": 0.5, "body": 0]),
        ]),
        ("London", [
            SynthPreset("London Steel-Pan", .phys, ["model": 5, "hardness": 0.6, "decay": 1.5, "tone": 0.6,
                "inharm": 0.3]),
            SynthPreset("London Dub-Saite", .phys, ["model": 0, "hardness": 0.3, "decay": 1, "tone": 0.3, "body": 0.6,
                "octave": -1]),
        ]),
        ("Glasgow", [
            SynthPreset("Glasgow Glöckchen", .phys, ["model": 4, "hardness": 1, "decay": 1.2, "tone": 0.9, "octave": 2]),
            SynthPreset("Glasgow Plink", .phys, ["model": 0, "hardness": 0.9, "decay": 0.5, "tone": 0.9, "detune": 10,
                "octave": 1]),
        ]),
        ("Tokyo", [
            SynthPreset("Tokyo Koto", .phys, ["model": 0, "hardness": 0.75, "decay": 2.5, "tone": 0.7, "inharm": 0.25,
                "position": 0.08, "body": 0.25]),
            SynthPreset("Tokyo Spieluhr", .phys, ["model": 4, "hardness": 0.8, "decay": 3, "tone": 0.7, "strum": 25,
                "chord": 11, "octave": 1]),
        ]),
        ("Köln", [
            SynthPreset("Köln Holzklopfer", .phys, ["model": 3, "hardness": 0.7, "decay": 0.25, "tone": 0.3]),
            SynthPreset("Köln Mikro-Marimba", .phys, ["model": 2, "hardness": 0.6, "decay": 0.3, "tone": 0.3,
                "body": 0.1]),
        ]),
        ("Detroit", [
            SynthPreset("Detroit Vibes", .phys, ["model": 2, "hardness": 0.45, "decay": 3, "tone": 0.6, "detune": 5,
                "chord": 8, "width": 0.9]),
            SynthPreset("Detroit Glasstab", .phys, ["model": 5, "hardness": 0.5, "decay": 2, "tone": 0.7, "chord": 8,
                "strum": 15]),
        ]),
    ])

    // MARK: Granular

    static let grain: Library = (categories: [
        ("Wolken", [
            SynthPreset("Körnerwolke", .grain, ["source": 1, "position": 0.3, "scan": 0.1, "spray": 0.4, "size": 0.12,
                "density": 40, "pitchRand": 15, "width": 0.8, "attack": 0.5, "release": 2, "length": hold]),
            SynthPreset("Glocken-Nebel", .grain, ["source": 2, "position": 0.05, "scan": 0.05, "spray": 0.3,
                "size": 0.2, "density": 25, "pitchRand": 10, "attack": 0.3, "release": 3]),
            SynthPreset("Rauschwind", .grain, ["source": 3, "scan": 0.3, "spray": 0.6, "size": 0.08, "density": 60,
                "width": 1, "attack": 1, "release": 2]),
        ]),
        ("Stimmen", [
            SynthPreset("Chor-Körner", .grain, ["source": 4, "scan": 0.25, "spray": 0.1, "size": 0.09, "density": 50,
                "pitchRand": 12, "chord": 3, "attack": 0.3, "release": 1.5]),
            SynthPreset("Vokal-Freeze", .grain, ["source": 4, "position": 0.5, "scan": 0, "spray": 0.02, "size": 0.15,
                "density": 35, "attack": 0.2, "release": 1]),
        ]),
        ("Stottern & Glitch", [
            SynthPreset("Stotter-Korn", .grain, ["source": 1, "size": 0.03, "density": 12, "spray": 0.8,
                "pitchRand": 300, "reverse": 0.4, "shape": 0.9, "length": 1]),
            SynthPreset("Rückwärts-Wolke", .grain, ["source": 2, "reverse": 1, "size": 0.25, "density": 20,
                "spray": 0.3, "attack": 0.5, "release": 2]),
            SynthPreset("Sample-Freeze", .grain, ["source": 0, "scan": 0, "spray": 0.03, "size": 0.1, "density": 40,
                "width": 0.7, "length": hold]),
        ]),
    ], kits: [
        ("Berlin", [
            SynthPreset("Berlin Rauschfeld", .grain, ["source": 3, "scan": 0.1, "spray": 0.5, "size": 0.3,
                "density": 15, "pitchRand": 50, "octave": -1, "attack": 2, "release": 4]),
            SynthPreset("Berlin Glitch-Staub", .grain, ["source": 1, "size": 0.015, "density": 80, "spray": 1,
                "pitchRand": 600, "shape": 1, "reverse": 0.5, "length": 0.5]),
        ]),
        ("London", [
            SynthPreset("London Jungle-Splitter", .grain, ["source": 0, "size": 0.04, "density": 25, "spray": 0.5,
                "reverse": 0.3, "shape": 0.8, "length": 1]),
            SynthPreset("London Atmo", .grain, ["source": 1, "scan": 0.15, "spray": 0.3, "size": 0.25, "density": 30,
                "pitchRand": 8, "attack": 1.5, "release": 3, "chord": 9]),
        ]),
        ("Glasgow", [
            SynthPreset("Glasgow Zerhackt", .grain, ["source": 4, "size": 0.02, "density": 60, "spray": 0.2,
                "pitchRand": 100, "shape": 1, "octave": 1, "length": 1]),
            SynthPreset("Glasgow Kristall", .grain, ["source": 2, "size": 0.05, "density": 90, "spray": 0.6,
                "pitchRand": 1200, "octave": 1, "attack": 0.05, "release": 1]),
        ]),
        ("Tokyo", [
            SynthPreset("Tokyo Kirakira", .grain, ["source": 2, "scan": 0.4, "spray": 0.5, "size": 0.06,
                "density": 70, "pitchRand": 700, "octave": 1, "attack": 0.1, "release": 1.5]),
            SynthPreset("Tokyo Kawaii-Chor", .grain, ["source": 4, "scan": 0.3, "size": 0.08, "density": 45,
                "pitchRand": 6, "chord": 3, "octave": 1, "attack": 0.1, "release": 1]),
        ]),
        ("Köln", [
            SynthPreset("Köln Mikro-Körner", .grain, ["source": 3, "size": 0.012, "density": 8, "spray": 1,
                "shape": 0.6, "length": 0.5]),
            SynthPreset("Köln Dub-Wolke", .grain, ["source": 1, "scan": -0.1, "size": 0.3, "density": 12,
                "spray": 0.4, "attack": 1, "release": 4, "octave": -1]),
        ]),
        ("Detroit", [
            SynthPreset("Detroit Stringsfeld", .grain, ["source": 1, "scan": 0.08, "spray": 0.15, "size": 0.2,
                "density": 30, "pitchRand": 6, "chord": 8, "attack": 1, "release": 2.5]),
            SynthPreset("Detroit Zeitlupe", .grain, ["source": 4, "scan": 0.05, "size": 0.25, "density": 25,
                "spray": 0.1, "attack": 1.5, "release": 3, "octave": -1]),
        ]),
    ])

    // MARK: Sampler

    static let sampler: Library = (categories: [
        ("Spielen", [
            SynthPreset("Sample chromatisch", .sampler, ["source": 0]),
            SynthPreset("Sample-Loop", .sampler, ["source": 0, "loop": 1, "attack": 0.01, "release": 0.3,
                "length": hold]),
            SynthPreset("Pendel-Loop", .sampler, ["source": 0, "loop": 2, "start": 0.2, "end": 0.6, "attack": 0.05,
                "release": 0.5, "length": hold]),
        ]),
        ("Eingebaute Klänge", [
            SynthPreset("Glockenspiel", .sampler, ["source": 2, "octave": 1, "decay": 1.5, "sustain": 0,
                "release": 1]),
            SynthPreset("Flächen-Sampler", .sampler, ["source": 1, "loop": 2, "start": 0.3, "end": 0.9,
                "attack": 0.4, "release": 1.5, "chord": 9, "length": hold]),
            SynthPreset("Vokal-Sampler", .sampler, ["source": 4, "loop": 1, "start": 0.1, "end": 0.5,
                "attack": 0.05, "release": 0.4]),
        ]),
        ("Lo-Fi", [
            SynthPreset("Alter Sampler", .sampler, ["source": 0, "crush": 0.5, "cutoff": 6000, "velFilter": 0.5]),
            SynthPreset("Kassette rückwärts", .sampler, ["source": 0, "reverse": 1, "crush": 0.2, "cutoff": 3500,
                "attack": 0.2]),
        ]),
    ], kits: [
        ("Berlin", [
            SynthPreset("Berlin Dunkler Loop", .sampler, ["source": 3, "loop": 2, "start": 0.3, "end": 0.7,
                "cutoff": 900, "reso": 0.4, "octave": -1, "attack": 0.5, "release": 2, "length": hold]),
            SynthPreset("Berlin Industrie-Hit", .sampler, ["source": 2, "crush": 0.6, "cutoff": 2500, "decay": 0.3,
                "sustain": 0, "octave": -2]),
        ]),
        ("London", [
            SynthPreset("London Break-Spieler", .sampler, ["source": 0, "length": 1, "decay": 0.3, "sustain": 0,
                "release": 0.05]),
            SynthPreset("London Rave-Vokal", .sampler, ["source": 4, "start": 0.1, "end": 0.4, "loop": 1,
                "crush": 0.25, "octave": 1, "length": 1]),
        ]),
        ("Glasgow", [
            SynthPreset("Glasgow Pitch-Vokal", .sampler, ["source": 4, "start": 0.25, "end": 0.5, "loop": 2,
                "octave": 1, "crush": 0.1]),
            SynthPreset("Glasgow Bonbon-Glocke", .sampler, ["source": 2, "octave": 2, "decay": 0.8, "sustain": 0,
                "crush": 0.15]),
        ]),
        ("Tokyo", [
            SynthPreset("Tokyo Sample-Pop", .sampler, ["source": 0, "start": 0.05, "decay": 0.4, "sustain": 0.3,
                "release": 0.2, "length": 1]),
            SynthPreset("Tokyo Spielzeug", .sampler, ["source": 2, "crush": 0.4, "octave": 1, "decay": 0.5,
                "sustain": 0]),
        ]),
        ("Köln", [
            SynthPreset("Köln Schnipsel", .sampler, ["source": 0, "start": 0.4, "end": 0.45, "decay": 0.06,
                "sustain": 0, "length": 0.25]),
            SynthPreset("Köln Rauschtupfer", .sampler, ["source": 3, "start": 0.2, "end": 0.25, "decay": 0.04,
                "sustain": 0, "cutoff": 5000, "reso": 0.5, "length": 0.25]),
        ]),
        ("Detroit", [
            SynthPreset("Detroit Chord-Memory", .sampler, ["source": 1, "chord": 8, "start": 0.3, "end": 0.8,
                "loop": 1, "decay": 0.5, "sustain": 0.4, "release": 0.4, "length": 1]),
            SynthPreset("Detroit Vocal-Hit", .sampler, ["source": 4, "start": 0.05, "end": 0.3, "decay": 0.3,
                "sustain": 0, "chord": 4]),
        ]),
    ])

    // MARK: Drone

    static let drone: Library = (categories: [
        ("Atmosphäre", [
            SynthPreset("Luftzug", .drone, ["tone": 0.1, "color": 0.4, "focus": 6, "partials": 6, "drift": 0.5,
                "motion": 0.1, "sweep": 0.4, "cutoff": 4000, "attack": 3, "release": 5]),
            SynthPreset("Orgelton", .drone, ["tone": 0.9, "color": 0.5, "partials": 8, "drift": 0.2, "sweep": 0,
                "cutoff": 8000, "attack": 0.8, "release": 2]),
            SynthPreset("Singende Röhre", .drone, ["tone": 0.3, "focus": 120, "partials": 6, "drift": 0.5,
                "motion": 0.2, "attack": 2, "release": 4]),
        ]),
        ("Dunkel", [
            SynthPreset("Tiefes Brummen", .drone, ["tone": 0.6, "color": 0.2, "partials": 5, "octave": -1,
                "drift": 0.4, "cutoff": 900, "attack": 2, "release": 4]),
            SynthPreset("Unterwelt", .drone, ["tone": 0.3, "color": 0.15, "focus": 40, "stretch": 0.3, "partials": 7,
                "octave": -2, "sweep": 0.5, "motion": 0.05, "cutoff": 1500, "crackle": 0.2]),
        ]),
        ("Metall & Glas", [
            SynthPreset("Metall-Drone", .drone, ["tone": 0.5, "stretch": 0.7, "partials": 8, "focus": 80,
                "drift": 0.6, "motion": 0.3, "cutoff": 6000]),
            SynthPreset("Glas-Schweben", .drone, ["tone": 0.8, "color": 0.8, "stretch": 0.4, "partials": 6,
                "drift": 0.7, "motion": 0.5, "octave": 1]),
            SynthPreset("Knister-Fläche", .drone, ["tone": 0.5, "color": 0.4, "partials": 5, "crackle": 0.6,
                "drift": 0.4, "cutoff": 2500, "chord": 8]),
        ]),
    ], kits: [
        ("Berlin", [
            SynthPreset("Berlin Bunker-Drone", .drone, ["tone": 0.2, "color": 0.2, "focus": 25, "partials": 4,
                "octave": -2, "sweep": 0.5, "motion": 0.04, "cutoff": 700, "attack": 4, "release": 6]),
            SynthPreset("Berlin Rauschschleier", .drone, ["tone": 0, "color": 0.6, "focus": 3, "partials": 3,
                "sweep": 0.6, "motion": 0.08, "cutoff": 6000, "width": 1]),
        ]),
        ("London", [
            SynthPreset("London Sub-Drone", .drone, ["tone": 1, "color": 0.1, "partials": 2, "octave": -2,
                "drift": 0.2, "cutoff": 400, "attack": 1, "release": 2]),
            SynthPreset("London Regen", .drone, ["tone": 0.05, "color": 0.7, "focus": 4, "crackle": 0.4,
                "partials": 4, "sweep": 0.3, "motion": 0.2, "width": 1]),
        ]),
        ("Glasgow", [
            SynthPreset("Glasgow Glitzer-Drone", .drone, ["tone": 0.7, "color": 0.9, "stretch": 0.3, "partials": 8,
                "drift": 0.8, "motion": 1.5, "octave": 1, "cutoff": 12000]),
            SynthPreset("Glasgow Sirenen-Nebel", .drone, ["tone": 0.4, "focus": 150, "partials": 5, "drift": 0.9,
                "motion": 0.8, "sweep": 0.5]),
        ]),
        ("Tokyo", [
            SynthPreset("Tokyo Nachtluft", .drone, ["tone": 0.4, "color": 0.6, "focus": 50, "partials": 6,
                "chord": 9, "drift": 0.4, "motion": 0.15, "attack": 2, "release": 3]),
            SynthPreset("Tokyo Neon-Summen", .drone, ["tone": 0.85, "color": 0.7, "partials": 4, "crackle": 0.1,
                "drift": 0.3, "motion": 2, "cutoff": 5000]),
        ]),
        ("Köln", [
            SynthPreset("Köln Dub-Raum", .drone, ["tone": 0.3, "color": 0.3, "focus": 60, "partials": 4,
                "drift": 0.5, "motion": 0.06, "sweep": 0.3, "cutoff": 1800, "crackle": 0.25, "release": 6]),
            SynthPreset("Köln Mikro-Rauschen", .drone, ["tone": 0, "color": 0.5, "focus": 10, "partials": 2,
                "crackle": 0.5, "cutoff": 3000, "attack": 0.5]),
        ]),
        ("Detroit", [
            SynthPreset("Detroit Morgennebel", .drone, ["tone": 0.6, "color": 0.45, "partials": 6, "chord": 8,
                "drift": 0.35, "motion": 0.1, "sweep": 0.3, "cutoff": 2500, "attack": 3, "release": 4]),
            SynthPreset("Detroit Maschinenhalle", .drone, ["tone": 0.4, "stretch": 0.5, "focus": 70, "partials": 7,
                "octave": -1, "crackle": 0.15, "motion": 0.07, "cutoff": 2000]),
        ]),
    ])

    // MARK: Chip (Welle: 0 Puls 12, 1 Puls 25, 2 Puls 50, 3 Dreieck, 4 Rauschen;
    // Arpeggio: 0 aus, 1 Dur, 2 Moll, 3 Oktave, 4 Quinte, 5 Dur 7, 6 Moll 7; Arp-Tempo: 0 1/16 … 3 50 Hz)

    static let chip: Library = (categories: [
        ("Melodie", [
            SynthPreset("Chip-Lead", .chip, ["wave": 1, "vibrato": 0.2, "vibRate": 6, "decay": 0.3, "sustain": 0.7,
                "release": 0.05]),
            SynthPreset("Chip-Puls", .chip, ["wave": 0, "pwm": 0.5, "sustain": 0.8]),
            SynthPreset("Chip-Flöte", .chip, ["wave": 3, "vibrato": 0.15, "vibRate": 5, "attack": 0.02,
                "sustain": 0.9, "release": 0.1]),
        ]),
        ("Arpeggio", [
            SynthPreset("Dur-Arp", .chip, ["wave": 2, "arp": 1, "arpSpeed": 3]),
            SynthPreset("Moll-Arp", .chip, ["wave": 1, "arp": 2, "arpSpeed": 2]),
            SynthPreset("Oktav-Hüpfer", .chip, ["wave": 0, "arp": 3, "arpSpeed": 1]),
        ]),
        ("Bass & Drums", [
            SynthPreset("Dreieck-Bass", .chip, ["wave": 3, "octave": -1, "decay": 0.4, "sustain": 0.8]),
            SynthPreset("Chip-Kick", .chip, ["wave": 3, "sweep": -24, "sweepTime": 0.08, "decay": 0.12, "sustain": 0,
                "octave": -1, "length": 1]),
            SynthPreset("Chip-Snare", .chip, ["wave": 4, "decay": 0.12, "sustain": 0, "octave": 1, "length": 1]),
            SynthPreset("Chip-Hat", .chip, ["wave": 4, "decay": 0.03, "sustain": 0, "octave": 2, "length": 0.5]),
        ]),
        ("Effekte", [
            SynthPreset("Laser", .chip, ["wave": 1, "sweep": -24, "sweepTime": 0.25, "decay": 0.3, "sustain": 0]),
            SynthPreset("Münze", .chip, ["wave": 0, "arp": 3, "arpSpeed": 3, "decay": 0.4, "sustain": 0,
                "octave": 1]),
            SynthPreset("Sprung", .chip, ["wave": 2, "sweep": 12, "sweepTime": 0.15, "decay": 0.2, "sustain": 0]),
        ]),
    ], kits: [
        ("Berlin", [
            SynthPreset("Berlin Chip-Bass", .chip, ["wave": 0, "octave": -1, "lofi": 0.3, "decay": 0.2,
                "sustain": 0.3, "length": 1]),
            SynthPreset("Berlin Rausch-Puls", .chip, ["wave": 4, "octave": -1, "lofi": 0.4, "decay": 0.5,
                "sustain": 0]),
        ]),
        ("London", [
            SynthPreset("London Chip-Rave", .chip, ["wave": 1, "arp": 2, "arpSpeed": 2, "detune": 12,
                "sustain": 0.8]),
            SynthPreset("London Chip-Reese", .chip, ["wave": 2, "detune": 20, "pwm": 0.7, "octave": -1,
                "sustain": 1, "length": hold]),
        ]),
        ("Glasgow", [
            SynthPreset("Glasgow Chip-Sirene", .chip, ["wave": 1, "vibrato": 0.8, "vibRate": 9, "detune": 15,
                "glide": 0.08, "octave": 1, "sustain": 1]),
            SynthPreset("Glasgow Bubblegum-Arp", .chip, ["wave": 0, "arp": 5, "arpSpeed": 3, "detune": 8,
                "octave": 1]),
        ]),
        ("Tokyo", [
            SynthPreset("Tokyo 8-Bit-Pop", .chip, ["wave": 1, "arp": 1, "arpSpeed": 2, "vibrato": 0.1,
                "vibRate": 6, "octave": 1]),
            SynthPreset("Tokyo Harajuku-Lead", .chip, ["wave": 0, "pwm": 0.4, "vibrato": 0.25, "vibRate": 7,
                "glide": 0.03, "detune": 6, "octave": 1, "sustain": 0.8]),
        ]),
        ("Köln", [
            SynthPreset("Köln Bit-Klick", .chip, ["wave": 4, "decay": 0.015, "sustain": 0, "octave": 2, "lofi": 0.5,
                "length": 0.25]),
            SynthPreset("Köln Dreieck-Tupfer", .chip, ["wave": 3, "decay": 0.08, "sustain": 0, "length": 0.5]),
        ]),
        ("Detroit", [
            SynthPreset("Detroit Chip-Stab", .chip, ["wave": 2, "arp": 6, "arpSpeed": 3, "decay": 0.25,
                "sustain": 0, "length": 1]),
            SynthPreset("Detroit Puls-Bass", .chip, ["wave": 1, "octave": -1, "pwm": 0.3, "decay": 0.3,
                "sustain": 0.5, "glide": 0.03]),
        ]),
    ])

    // MARK: Streicher (Besetzung: 0 Solo, 1 Kammer, 2 Sektion, 3 Orchester; Instrument: 0 Violine, 1 Bratsche,
    // 2 Cello, 3 Kontrabass; Spielweise: 0 Legato, 1 Marcato, 2 Spiccato, 3 Pizzicato, 4 Tremolo, 5 Flageolett)

    static let strings: Library = (categories: [
        ("Ensembles", [
            SynthPreset("Streicher-Fläche", .strings, ["section": 3, "body": 0, "artic": 0, "attack": 0.8,
                "release": 2, "detune": 12, "vibrato": 0.3, "cutoff": 6000, "chord": 9, "length": hold]),
            SynthPreset("Kammer-Ensemble", .strings, ["section": 1, "body": 1, "artic": 0, "attack": 0.3,
                "release": 1, "vibrato": 0.4, "length": hold]),
            SynthPreset("Cello-Sektion", .strings, ["section": 2, "body": 2, "artic": 0, "attack": 0.4,
                "release": 1.2, "vibrato": 0.35, "cutoff": 4000, "length": hold]),
            SynthPreset("Kontrabass-Fundament", .strings, ["section": 2, "body": 3, "artic": 0, "octave": -1,
                "attack": 0.2, "release": 0.8, "vibrato": 0.15, "cutoff": 2000, "pressure": 0.55, "length": hold]),
        ]),
        ("Solo", [
            SynthPreset("Solo-Violine", .strings, ["section": 0, "body": 0, "artic": 0, "octave": 1, "vibrato": 0.55,
                "vibRate": 5.8, "vibDelay": 0.3, "attack": 0.12, "release": 0.5, "glide": 0.06, "length": hold]),
            SynthPreset("Solo-Bratsche", .strings, ["section": 0, "body": 1, "artic": 0, "vibrato": 0.5,
                "vibRate": 5.2, "attack": 0.15, "release": 0.6, "position": 0.35, "glide": 0.05, "length": hold]),
            SynthPreset("Solo-Cello", .strings, ["section": 0, "body": 2, "artic": 0, "octave": -1, "vibrato": 0.5,
                "vibRate": 5, "attack": 0.18, "release": 0.8, "pressure": 0.55, "glide": 0.08, "length": hold]),
        ]),
        ("Kurz", [
            SynthPreset("Spiccato-Ostinato", .strings, ["section": 2, "body": 0, "artic": 2, "pressure": 0.6,
                "vibrato": 0, "length": 1]),
            SynthPreset("Marcato-Stabs", .strings, ["section": 3, "body": 0, "artic": 1, "chord": 4, "pressure": 0.7,
                "cutoff": 9000, "release": 0.3, "length": 2]),
            SynthPreset("Pizzicato", .strings, ["section": 2, "body": 0, "artic": 3, "pressure": 0.4, "release": 0.4]),
            SynthPreset("Pizz-Bass", .strings, ["section": 0, "body": 3, "artic": 3, "octave": -1, "pressure": 0.5,
                "release": 0.6]),
        ]),
        ("Texturen", [
            SynthPreset("Tremolo-Spannung", .strings, ["section": 3, "body": 1, "artic": 4, "position": 0.7,
                "tremRate": 14, "attack": 0.5, "release": 1.5, "chord": 4, "length": hold]),
            SynthPreset("Flageolett-Glitzer", .strings, ["section": 2, "body": 0, "artic": 5, "octave": 1,
                "attack": 0.5, "release": 2, "vibrato": 0.2, "length": hold]),
            SynthPreset("Sul ponticello", .strings, ["section": 3, "body": 0, "artic": 4, "position": 0.95,
                "pressure": 0.6, "tremRate": 18, "vibrato": 0, "attack": 0.3, "release": 1, "length": hold]),
            SynthPreset("Sul tasto Hauch", .strings, ["section": 2, "body": 1, "artic": 0, "position": 0,
                "air": 0.6, "pressure": 0.2, "vibrato": 0.2, "attack": 1, "release": 2, "length": hold]),
        ]),
        ("IDM & Glitch", [
            SynthPreset("Kratz-Bogen", .strings, ["section": 0, "body": 2, "artic": 0, "pressure": 1, "position": 0.85,
                "air": 0.7, "vibrato": 0, "attack": 0.01, "release": 0.1, "length": 1]),
            SynthPreset("Pizz-Glitch", .strings, ["section": 1, "body": 0, "artic": 3, "octave": 1, "pressure": 1,
                "length": 0.25, "release": 0.05]),
            SynthPreset("Hyper-Stab", .strings, ["section": 3, "body": 0, "artic": 1, "chord": 10, "octave": 1,
                "detune": 25, "cutoff": 12000, "pressure": 0.8, "length": 2]),
        ]),
    ], kits: [
        ("Berlin", [
            SynthPreset("Berlin Dunkel-Tremolo", .strings, ["section": 3, "body": 2, "artic": 4, "position": 0.85,
                "cutoff": 2500, "octave": -1, "attack": 0.6, "release": 2, "length": hold]),
            SynthPreset("Berlin Kratz-Ostinato", .strings, ["section": 1, "body": 2, "artic": 2, "pressure": 0.9,
                "position": 0.8, "octave": -1, "vibrato": 0]),
        ]),
        ("London", [
            SynthPreset("London Jungle-Stab", .strings, ["section": 3, "body": 0, "artic": 1, "chord": 4,
                "pressure": 0.65, "length": 1]),
            SynthPreset("London Dub-Fläche", .strings, ["section": 2, "body": 1, "artic": 0, "chord": 8, "attack": 1,
                "release": 3, "cutoff": 3000, "length": hold]),
        ]),
        ("Glasgow", [
            SynthPreset("Glasgow Rave-Streicher", .strings, ["section": 3, "body": 0, "artic": 0, "chord": 3,
                "attack": 0.05, "release": 0.6, "detune": 20, "octave": 1, "cutoff": 10000, "length": hold]),
            SynthPreset("Glasgow Pizz-Hüpfer", .strings, ["section": 1, "body": 0, "artic": 3, "octave": 1,
                "detune": 8, "pressure": 0.6]),
        ]),
        ("Tokyo", [
            SynthPreset("Tokyo Anime-Streicher", .strings, ["section": 3, "body": 0, "artic": 0, "octave": 1,
                "vibrato": 0.5, "attack": 0.3, "release": 1.5, "chord": 9, "length": hold]),
            SynthPreset("Tokyo Flageolett-Pop", .strings, ["section": 1, "body": 0, "artic": 5, "octave": 1,
                "glide": 0.03, "attack": 0.05, "release": 0.8]),
        ]),
        ("Köln", [
            SynthPreset("Köln Mikro-Pizz", .strings, ["section": 0, "body": 0, "artic": 3, "octave": 2,
                "pressure": 0.3, "length": 0.25, "release": 0.03]),
            SynthPreset("Köln Glas-Fläche", .strings, ["section": 3, "body": 0, "artic": 5, "position": 0.9,
                "attack": 1.5, "release": 3, "chord": 11, "length": hold]),
        ]),
        ("Detroit", [
            SynthPreset("Detroit Streicher-Stab", .strings, ["section": 2, "body": 1, "artic": 1, "chord": 8,
                "cutoff": 5000, "length": 1]),
            SynthPreset("Detroit Sci-Fi-Fläche", .strings, ["section": 3, "body": 0, "artic": 0, "chord": 10,
                "attack": 1.2, "release": 2.5, "detune": 15, "vibrato": 0.2, "length": hold]),
        ]),
    ])

    // MARK: Sprachcomputer (Abspielen: 0 Satz, 1 Wort, 2 Silbe, 3 Zufall; Quelle: 0 Säge, 1 Puls, 2 Mensch, 3 Flüstern;
    // Kopfgröße −1 riesig … 1 winzig)

    // Erstmal nur natürliche Stimmen (menschlicher Sprechapparat): sprechen und singen, männlich und weiblich.
    // Englische Wörter im Text werden erkannt und englisch ausgesprochen.
    static let robo: Library = (categories: [
        ("Sprechen", [
            SynthPreset("Sprecher", .robo, ["source": 2, "intonation": 0.5, "breath": 0.1, "bright": 12000],
                text: "Guten Abend. Ich bin eine menschliche Stimme. Hello, nice to meet you!"),
            SynthPreset("Sprecherin", .robo, ["source": 2, "formant": 0.3, "octave": 1, "intonation": 0.55,
                "breath": 0.15, "bright": 12000], text: "Hallo, schön dass du da bist. How are you today?"),
        ]),
        ("Singen", [
            SynthPreset("Sänger", .robo, ["mode": 2, "source": 2, "vibrato": 0.5, "breath": 0.1, "bright": 12000,
                "length": hold], text: "La la la, ich singe für dich"),
            SynthPreset("Sängerin", .robo, ["mode": 2, "source": 2, "formant": 0.3, "octave": 1, "vibrato": 0.5,
                "breath": 0.15, "bright": 12000, "length": hold], text: "Oh baby, I love you"),
        ]),
    ], kits: [])
}
