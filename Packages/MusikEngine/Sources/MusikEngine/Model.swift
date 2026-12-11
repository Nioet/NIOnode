import DSPCore
import Foundation

/// Eine Zeile einer Spur im Tracker.
/// Schritt-Wert: ein Klangparameter des Generators der Spur, nur für diesen einen Schlag.
public struct ParamLock: Codable, Equatable, Hashable, Sendable {
    /// Nummer des Parameters (TrackParam / SlicerParam / BassParam, je nach Generator)
    public var param: Int
    /// 0...1
    public var value: Float

    public init(param: Int, value: Float) {
        self.param = param
        self.value = value
    }

    enum CodingKeys: String, CodingKey { case param = "p", value = "v" }
}

public struct Cell: Codable, Equatable, Hashable, Sendable {
    /// 0 = kein Trigger, 1...255
    public var velocity: Int
    /// Halbtöne relativ zur Grundstimmung, -24...24
    public var pitch: Int
    /// 0 = immer, sonst 1...99 %
    public var probability: Int
    /// Wiederholungen innerhalb der Row, 1...8
    public var ratchet: Int
    /// Micro-Timing in Zehnteln einer halben Row, -9...9
    public var offset: Int
    /// Schritt-Werte (höchstens `maxLocks`)
    public var locks: [ParamLock]
    /// Glitch auf diesem Schritt: 0 = keiner, sonst `StepGlitch`
    public var glitch: Int

    public static let velocityRange = 0...255
    /// Halbtöne; beim Bass-Synth ist 0 = C-2, also C0…C6
    public static let pitchRange = -24...48
    public static let probabilityRange = 0...99
    public static let ratchetRange = 1...8
    public static let offsetRange = -9...9
    public static let glitchRange = 0...(StepGlitch.allCases.count)
    public static let empty = Cell()
    public static let maxLocks = Int(MK_MAX_LOCKS)

    public init(velocity: Int = 0, pitch: Int = 0, probability: Int = 0, ratchet: Int = 1, offset: Int = 0,
                locks: [ParamLock] = [], glitch: Int = 0) {
        self.glitch = glitch
        self.velocity = velocity
        self.pitch = pitch
        self.probability = probability
        self.ratchet = ratchet
        self.offset = offset
        self.locks = locks
    }

    public func lock(_ param: Int) -> Float? { locks.first { $0.param == param }?.value }

    public var hasTrigger: Bool { velocity > 0 }

    public func sanitized() -> Cell {
        Cell(velocity: velocity.clamped(to: Self.velocityRange),
             pitch: pitch.clamped(to: Self.pitchRange),
             probability: probability.clamped(to: Self.probabilityRange),
             ratchet: ratchet.clamped(to: Self.ratchetRange),
             offset: offset.clamped(to: Self.offsetRange),
             locks: Self.cleaned(locks),
             glitch: glitch.clamped(to: Self.glitchRange))
    }

    /// Ein Wert je Parameter (der letzte gewinnt), höchstens `maxLocks`, Werte 0...1
    static func cleaned(_ locks: [ParamLock]) -> [ParamLock] {
        var out: [ParamLock] = []
        for l in locks where l.param >= 0 {
            out.removeAll { $0.param == l.param }
            out.append(ParamLock(param: l.param, value: l.value.clamped(to: 0...1)))
        }
        return Array(out.suffix(maxLocks))
    }

    var coreCell: MKCell {
        var c = MKCell()
        c.velocity = Float(velocity) / 255
        c.pitch = Float(pitch)
        c.probability = probability == 0 ? 1 : Float(probability) / 100
        c.ratchet = Int32(ratchet)
        c.offset = Float(offset) / 20
        c.lockCount = Int32(locks.count)
        c.glitch = Int32(glitch)
        withUnsafeMutableBytes(of: &c.lockParam) { raw in
            let p = raw.bindMemory(to: Int32.self)
            for (i, l) in locks.prefix(Self.maxLocks).enumerated() { p[i] = Int32(l.param) }
        }
        withUnsafeMutableBytes(of: &c.lockValue) { raw in
            let v = raw.bindMemory(to: Float.self)
            for (i, l) in locks.prefix(Self.maxLocks).enumerated() { v[i] = l.value }
        }
        return c
    }

    enum CodingKeys: String, CodingKey { case v, p, prob, r, o, l, g }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(velocity: try c.decodeIfPresent(Int.self, forKey: .v) ?? 0,
                  pitch: try c.decodeIfPresent(Int.self, forKey: .p) ?? 0,
                  probability: try c.decodeIfPresent(Int.self, forKey: .prob) ?? 0,
                  ratchet: try c.decodeIfPresent(Int.self, forKey: .r) ?? 1,
                  offset: try c.decodeIfPresent(Int.self, forKey: .o) ?? 0,
                  locks: try c.decodeIfPresent([ParamLock].self, forKey: .l) ?? [],
                  glitch: try c.decodeIfPresent(Int.self, forKey: .g) ?? 0)
        self = sanitized()
    }

    public func encode(to encoder: Encoder) throws {
        // Kompakt: nur Felder schreiben, die vom Standard abweichen.
        var c = encoder.container(keyedBy: CodingKeys.self)
        if velocity != 0 { try c.encode(velocity, forKey: .v) }
        if pitch != 0 { try c.encode(pitch, forKey: .p) }
        if probability != 0 { try c.encode(probability, forKey: .prob) }
        if ratchet != 1 { try c.encode(ratchet, forKey: .r) }
        if offset != 0 { try c.encode(offset, forKey: .o) }
        if !locks.isEmpty { try c.encode(locks, forKey: .l) }
        if glitch != 0 { try c.encode(glitch, forKey: .g) }
    }
}

/// Glitch pro Schritt: verbiegt den Klang der Spur für die Dauer einer Row.
public enum StepGlitch: Int, CaseIterable, Sendable {
    case stutter = 1, grain, reverse, brake

    public var letter: String { ["S", "K", "R", "B"][rawValue - 1] }
    public var name: String { ["Stutter", "Körner", "Rückwärts", "Bremse"][rawValue - 1] }
    public var summary: String {
        switch self {
        case .stutter: "wiederholt den Anfang des Schritts in schnellen Schleifen"
        case .grain: "zerkrümelt die letzten Momente in zufällige Körner"
        case .reverse: "spielt den vorigen Schritt rückwärts"
        case .brake: "Bandbremse – die Tonhöhe fällt bis zum Stillstand"
        }
    }
}

/// Die Noten einer Spur. Jede Spur hat ihre eigene Länge (Polymetrik).
public struct TrackPattern: Codable, Equatable, Sendable {
    public var length: Int
    public var cells: [Cell]

    public init(length: Int = 16, cells: [Cell] = Array(repeating: .empty, count: maxRows)) {
        self.length = length.clamped(to: 1...maxRows)
        self.cells = Self.normalized(cells)
    }

    static func normalized(_ cells: [Cell]) -> [Cell] {
        if cells.count == maxRows { return cells }
        return Array((cells + Array(repeating: .empty, count: maxRows)).prefix(maxRows))
    }

    enum CodingKeys: String, CodingKey { case length, cells }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(length: try c.decodeIfPresent(Int.self, forKey: .length) ?? 16,
                  cells: try c.decodeIfPresent([Cell].self, forKey: .cells) ?? [])
    }
}

/// Klang und Mix-Einstellungen einer Spur.
public struct Voice: Codable, Equatable, Sendable {
    public var name: String
    public var params: [Float]
    public var muted: Bool
    public var solo: Bool
    /// Automatische Mutation pro Takt, 0 = aus
    public var evolve: Float
    /// Klangquelle: FM-Drum oder Slicer
    public var generator: Generator
    /// Slicer-Parameter (normiert)
    public var slicer: [Float]
    /// Sample für den Slicer
    public var sample: Sample?
    /// Bass-Synth-Parameter (normiert)
    public var bass: [Float]
    /// Poly-Synth-Parameter (normiert)
    public var poly: [Float]
    /// Sprach-Generator: Wiedergabe-Regler (normiert) und Text mit Aufnahme
    public var speech: [Float]
    public var speechClip: SpeechClip?
    /// Blech-Parameter (normiert)
    public var brass: [Float]
    /// Regler der neuen Generatoren (Wavetable, Physik, Granular, Sampler, Drone, Chip), je Generator normiert
    public var synth: [String: [Float]] = [:]
    /// Sprachcomputer: der gesprochene Text (nil = Standardtext)
    public var robo: String?
    /// 0...1: jeder Schlag weicht zufällig von den Klangwerten ab
    public var variation: Float
    /// Spur in Benutzung (false = gelöschter Generator, Platz für einen neuen)
    public var enabled: Bool
    /// Kanal-Lautstärke (normiert, `ChannelVolume.unity` = unverändert)
    public var volume: Float = ChannelVolume.unity
    /// true = selbst eingegebener Name; sonst übernimmt die Spur beim Presetwechsel den Preset-Namen
    public var customName: Bool

    /// Sieht der Name automatisch vergeben aus (Generator-Standard, Preset-Name, ggf. mit Nummer, Sample-Name)?
    public static func isAutomaticName(_ name: String, sample: Sample? = nil) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return true }
        var base = trimmed
        if let space = base.lastIndex(of: " "), Int(base[base.index(after: space)...]) != nil {
            base = String(base[..<space])
        }
        let auto = Set(Generator.allCases.map(\.defaultName) + ["Spur"]
            + VoicePreset.everything.map(\.name) + BassPreset.everything.map(\.name) + PolyPreset.everything.map(\.name) + BrassPreset.everything.map(\.name)
            + SynthPreset.everything.map(\.name))
        if auto.contains(base) || auto.contains(trimmed) { return true }
        if let sample, trimmed == String(sample.name.prefix(14)) { return true }
        return false
    }

    public init(name: String, params: [Float]? = nil, muted: Bool = false, solo: Bool = false, evolve: Float = 0,
                generator: Generator = .fm, slicer: [Float]? = nil, sample: Sample? = nil, bass: [Float]? = nil,
                variation: Float = 0, enabled: Bool = true, poly: [Float]? = nil, customName: Bool = false,
                speech: [Float]? = nil, speechClip: SpeechClip? = nil, brass: [Float]? = nil) {
        self.enabled = enabled
        self.brass = BrassParam.allCases.map { p in
            let given = brass ?? BrassParam.defaults
            return p.rawValue < given.count ? given[p.rawValue].clamped(to: 0...1) : p.defaultValue
        }
        self.speech = SpeechParam.allCases.map { p in
            let given = speech ?? SpeechParam.defaults
            return p.rawValue < given.count ? given[p.rawValue].clamped(to: 0...1) : p.defaultValue
        }
        self.speechClip = speechClip
        self.customName = customName
        self.poly = PolyParam.allCases.map { p in
            let given = poly ?? PolyParam.defaults
            return p.rawValue < given.count ? given[p.rawValue].clamped(to: 0...1) : p.defaultValue
        }
        self.name = name
        self.params = Self.normalized(params ?? TrackParam.allCases.map(\.defaultValue))
        self.muted = muted
        self.solo = solo
        self.evolve = evolve
        self.generator = generator
        self.slicer = Self.normalizedSlicer(slicer ?? SlicerParam.defaults)
        self.sample = sample
        self.bass = Self.normalizedBass(bass ?? BassParam.defaults)
        self.variation = variation.clamped(to: 0...1)
    }

    public init(preset: VoicePreset) {
        self.init(name: preset.name, params: preset.values)
    }

    public subscript(_ p: TrackParam) -> Float {
        get { params[p.rawValue] }
        set { params[p.rawValue] = newValue.clamped(to: 0...1) }
    }

    public subscript(_ p: SlicerParam) -> Float {
        get { slicer[p.rawValue] }
        set { slicer[p.rawValue] = newValue.clamped(to: 0...1) }
    }

    public subscript(_ p: PolyParam) -> Float {
        get { poly[p.rawValue] }
        set { poly[p.rawValue] = newValue.clamped(to: 0...1) }
    }

    public subscript(_ p: BrassParam) -> Float {
        get { brass[p.rawValue] }
        set { brass[p.rawValue] = newValue.clamped(to: 0...1) }
    }

    public subscript(_ p: SpeechParam) -> Float {
        get { speech[p.rawValue] }
        set { speech[p.rawValue] = newValue.clamped(to: 0...1) }
    }

    public subscript(_ p: BassParam) -> Float {
        get { bass[p.rawValue] }
        set { bass[p.rawValue] = newValue.clamped(to: 0...1) }
    }

    static func normalizedBass(_ values: [Float]) -> [Float] {
        BassParam.allCases.map { p in
            p.rawValue < values.count ? values[p.rawValue].clamped(to: 0...1) : p.defaultValue
        }
    }

    static func normalizedSlicer(_ values: [Float]) -> [Float] {
        SlicerParam.allCases.map { p in
            p.rawValue < values.count ? values[p.rawValue].clamped(to: 0...1) : p.defaultValue
        }
    }

    static func normalized(_ values: [Float]) -> [Float] {
        TrackParam.allCases.map { p in
            p.rawValue < values.count ? values[p.rawValue].clamped(to: 0...1) : p.defaultValue
        }
    }

    enum CodingKeys: String, CodingKey { case name, params, muted, solo, evolve, generator, slicer, sample, bass, variation, enabled = "on", poly, customName = "named", speech, speechClip = "talk", brass, volume = "vol", synth = "syn", robo }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decodeIfPresent(String.self, forKey: .name) ?? "Spur",
                  params: try c.decodeIfPresent([Float].self, forKey: .params),
                  muted: try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false,
                  solo: try c.decodeIfPresent(Bool.self, forKey: .solo) ?? false,
                  evolve: try c.decodeIfPresent(Float.self, forKey: .evolve) ?? 0,
                  generator: (try? c.decodeIfPresent(Generator.self, forKey: .generator)) ?? .fm,
                  slicer: try c.decodeIfPresent([Float].self, forKey: .slicer),
                  sample: try? c.decodeIfPresent(Sample.self, forKey: .sample),
                  bass: try c.decodeIfPresent([Float].self, forKey: .bass),
                  variation: try c.decodeIfPresent(Float.self, forKey: .variation) ?? 0,
                  enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
                  poly: try c.decodeIfPresent([Float].self, forKey: .poly),
                  speech: try c.decodeIfPresent([Float].self, forKey: .speech),
                  speechClip: try? c.decodeIfPresent(SpeechClip.self, forKey: .speechClip),
                  brass: try c.decodeIfPresent([Float].self, forKey: .brass))
        customName = try c.decodeIfPresent(Bool.self, forKey: .customName)
            ?? !Self.isAutomaticName(name, sample: sample)
        volume = (try c.decodeIfPresent(Float.self, forKey: .volume) ?? ChannelVolume.unity).clamped(to: 0...1)
        synth = try c.decodeIfPresent([String: [Float]].self, forKey: .synth) ?? [:]
        robo = try c.decodeIfPresent(String.self, forKey: .robo)
    }
}

/// Ein komplettes Projekt – das, was gespeichert und zwischen Geräten synchronisiert wird.
public struct Project: Codable, Equatable, Sendable {
    public var version: Int
    public var bpm: Float
    public var swing: Float
    /// Pattern-Bank je Spur (mind. 1, höchstens `maxPatterns`)
    public var banks: [[TrackPattern]]
    /// Gerade bearbeitetes (und im Loop-Modus gespieltes) Pattern je Spur
    public var editPatterns: [Int]
    public var song: Song
    public var playMode: PlayMode
    public var voices: [Voice]
    public var graph: Graph
    /// Anzeige-Reihenfolge der Spuren (Tracker von links nach rechts, Song von oben nach unten)
    public var trackOrder: [Int]
    public var trackGroups: [TrackGroup]

    public static let currentVersion = 4

    /// `patterns` = je Spur ein Pattern (Kurzform); `banks` hat Vorrang.
    /// `graph == nil` → Standard-Verkabelung mit den Delay-Sends des Standard-Kits.
    public init(bpm: Float = 120, swing: Float = 0, patterns: [TrackPattern] = [], voices: [Voice] = [], graph: Graph? = nil,
                banks: [[TrackPattern]]? = nil, editPatterns: [Int]? = nil, song: Song? = nil, playMode: PlayMode = .loop,
                trackOrder: [Int] = [], trackGroups: [TrackGroup] = []) {
        self.version = Self.currentVersion
        self.bpm = bpm.clamped(to: 20...400)
        self.swing = swing.clamped(to: 0...1)
        let given = banks ?? patterns.map { [$0] }
        let normalizedBanks: [[TrackPattern]] = (0..<maxTracks).map { t in
            let bank = t < given.count ? Array(given[t].prefix(maxPatterns)) : []
            return bank.isEmpty ? [TrackPattern()] : bank
        }
        self.banks = normalizedBanks
        let edits = editPatterns ?? []
        self.editPatterns = (0..<maxTracks).map { t in
            (t < edits.count ? edits[t] : 0).clamped(to: 0...(normalizedBanks[t].count - 1))
        }
        self.song = song ?? Song()
        self.playMode = playMode
        let defaults = VoicePreset.defaultKit
        self.voices = (0..<maxTracks).map { i in
            if i < voices.count { return voices[i] }
            // freie Plätze: ausgeschaltet (nur ein ganz neues Projekt bekommt das Standard-Kit)
            var v = Voice(preset: defaults[i % defaults.count])
            v.enabled = voices.isEmpty && i < defaults.count
            return v
        }
        self.graph = graph ?? Graph.standard(sends: defaults.map(\.send))
        self.trackGroups = TrackOrdering.cleaned(trackGroups)
        self.trackOrder = TrackOrdering.grouped(trackOrder, self.trackGroups)
        // Leere Namen (alte Dateien, geleertes Namensfeld) bekommen einen automatischen
        for t in self.voices.indices where self.voices[t].enabled
            && self.voices[t].name.trimmingCharacters(in: .whitespaces).isEmpty {
            self.voices[t].name = self.automaticName(track: t)
            self.voices[t].customName = false
        }
    }

    /// Automatischer Name: Sample-Name beim Slicer, sonst der Generator-Name – durchnummeriert, falls schon vergeben
    public func automaticName(track t: Int, base: String? = nil) -> String {
        let v = voices[t]
        var base = base ?? v.generator.defaultName
        if base == v.generator.defaultName, v.generator == .slicer, let s = v.sample?.name, !s.isEmpty { base = s }
        let taken = Set(voices.indices.filter { $0 != t && voices[$0].enabled }.map { voices[$0].name })
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// Die gerade bearbeiteten Patterns, eins je Spur.
    public var patterns: [TrackPattern] {
        get { (0..<maxTracks).map { banks[$0][editPatterns[$0]] } }
        set {
            for t in 0..<min(maxTracks, newValue.count) { banks[t][editPatterns[t]] = newValue[t] }
        }
    }

    public func isAudible(_ track: Int) -> Bool {
        let anySolo = voices.contains(where: \.solo)
        let v = voices[track]
        return v.enabled && !v.muted && (!anySolo || v.solo)
    }

    enum CodingKeys: String, CodingKey { case version, bpm, swing, patterns, banks, editPatterns, song, playMode, voices, graph, fx, trackOrder = "order", trackGroups = "groups" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let graph = try c.decodeIfPresent(Graph.self, forKey: .graph)
            ?? Self.legacyGraph(fx: try c.decodeIfPresent([Float].self, forKey: .fx),
                                voices: try c.decodeIfPresent([LegacyVoice].self, forKey: .voices))
        self.init(bpm: try c.decodeIfPresent(Float.self, forKey: .bpm) ?? 120,
                  swing: try c.decodeIfPresent(Float.self, forKey: .swing) ?? 0,
                  patterns: try c.decodeIfPresent([TrackPattern].self, forKey: .patterns) ?? [],
                  voices: try c.decodeIfPresent([Voice].self, forKey: .voices) ?? [],
                  graph: graph,
                  banks: try c.decodeIfPresent([[TrackPattern]].self, forKey: .banks),
                  editPatterns: try c.decodeIfPresent([Int].self, forKey: .editPatterns),
                  song: try c.decodeIfPresent(Song.self, forKey: .song),
                  playMode: (try? c.decodeIfPresent(PlayMode.self, forKey: .playMode)) ?? .loop,
                  trackOrder: (try? c.decodeIfPresent([Int].self, forKey: .trackOrder)) ?? [],
                  trackGroups: (try? c.decodeIfPresent([TrackGroup].self, forKey: .trackGroups)) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(bpm, forKey: .bpm)
        try c.encode(swing, forKey: .swing)
        try c.encode(banks, forKey: .banks)
        try c.encode(editPatterns, forKey: .editPatterns)
        try c.encode(song, forKey: .song)
        try c.encode(playMode, forKey: .playMode)
        try c.encode(voices, forKey: .voices)
        try c.encode(graph, forKey: .graph)
        try c.encode(trackOrder, forKey: .trackOrder)
        if !trackGroups.isEmpty { try c.encode(trackGroups, forKey: .trackGroups) }
    }

    /// Version 1 hatte eine feste Effektkette (`fx`) und einen Delay-Send pro Spur (15. Klangparameter).
    private struct LegacyVoice: Decodable { var params: [Float]? }

    private static func legacyGraph(fx: [Float]?, voices: [LegacyVoice]?) -> Graph? {
        guard let fx, fx.count >= 14 else { return nil }
        let sends = (voices ?? []).map { v in (v.params?.count ?? 0) > 14 ? v.params![14] : 0 }
        return Graph.standard(
            sends: sends,
            effectParams: [
                .stutter: [0, fx[1], fx[2], fx[3]],
                .crush: [fx[4], fx[5], fx[6]],
                .filter: [fx[7], fx[8], fx[9]],
                .delay: [fx[10], fx[11], 0, 1],
            ],
            delayReturn: fx[12],
            masterVolume: fx[13])
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> Project {
        try JSONDecoder().decode(Project.self, from: data)
    }

    public static func load(from url: URL) throws -> Project {
        try decode(Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jsonData().write(to: url, options: .atomic)
    }
}

extension Comparable {
    public func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
