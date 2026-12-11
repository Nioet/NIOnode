import DSPCore
import Foundation

/// Ein Knoten in der Maschinen-Ansicht.
public enum NodeID: Hashable, Sendable, Codable, CustomStringConvertible {
    case track(Int)
    case effect(Int)  // Slot 0...31
    case master
    case lfo(Int)     // Modulator 0...15 (kein Audio, bewegt Regler)

    /// Index im Signalgraphen des C++-Kerns
    public var coreIndex: Int32 {
        switch self {
        case .track(let t): Int32(t)
        case .master: MK_NODE_MASTER
        case .effect(let slot): MK_NODE_FIRST_EFFECT + Int32(slot)
        case .lfo: -1
        }
    }

    /// Klingt die Maschine (hat Pegel, Audio-Kabel)? LFOs nicht.
    public var isAudio: Bool {
        if case .lfo = self { return false }
        return true
    }

    public var isLFO: Bool { !isAudio }

    public var canOutput: Bool { self != .master && isAudio }
    public var canInput: Bool {
        switch self {
        case .track, .lfo: false
        default: true
        }
    }

    public var description: String {
        switch self {
        case .track(let t): "t\(t)"
        case .effect(let s): "e\(s)"
        case .master: "m"
        case .lfo(let i): "l\(i)"
        }
    }

    init?(string: String) {
        if string == "m" { self = .master; return }
        guard let kind = string.first, let n = Int(string.dropFirst()) else { return nil }
        switch kind {
        case "t" where (0..<maxTracks).contains(n): self = .track(n)
        case "e" where (0..<maxEffects).contains(n): self = .effect(n)
        case "l" where (0..<maxLFOs).contains(n): self = .lfo(n)
        default: return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let id = NodeID(string: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unbekannter Knoten \(s)"))
        }
        self = id
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

public struct Point: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

public struct Connection: Codable, Equatable, Hashable, Sendable {
    public var from: NodeID
    public var to: NodeID
    /// 0...1.5 (100 % = 1)
    public var gain: Float

    public init(_ from: NodeID, _ to: NodeID, gain: Float = 1) {
        self.from = from
        self.to = to
        self.gain = gain.clamped(to: 0...1.5)
    }
}

public struct EffectMachine: Codable, Equatable, Sendable, Identifiable {
    public var id: Int  // Slot
    public var kind: MachineKind
    public var name: String
    public var params: [Float]
    public var position: Point
    /// Effekt-Patterns (Automation der Regler)
    public var patterns: [EffectPattern]
    /// Das Pattern, das im Loop-Modus läuft und im Editor offen ist
    public var editPattern: Int
    /// Stumm: Ausgang still. Umgangen (Bypass): Eingang geht unbearbeitet durch.
    public var muted: Bool
    public var bypassed: Bool

    public init(id: Int, kind: MachineKind, name: String? = nil, params: [Float]? = nil, position: Point,
                patterns: [EffectPattern] = [], editPattern: Int = 0, muted: Bool = false, bypassed: Bool = false) {
        self.muted = muted
        self.bypassed = bypassed
        self.id = id
        self.kind = kind
        self.name = name ?? kind.name
        let defaults = kind.defaults
        let given = params ?? defaults
        self.params = defaults.indices.map { i in i < given.count ? given[i].clamped(to: 0...1) : defaults[i] }
        self.params[0] = kind.isMomentary(0) ? 0 : self.params[0]
        self.position = position
        self.patterns = Array(patterns.prefix(maxEffectPatterns))
        self.editPattern = self.patterns.isEmpty ? 0 : editPattern.clamped(to: 0...(self.patterns.count - 1))
    }

    /// Das offene Effekt-Pattern (nil = noch keins angelegt)
    public var currentPattern: EffectPattern? { patterns.indices.contains(editPattern) ? patterns[editPattern] : nil }

    enum CodingKeys: String, CodingKey { case id, kind, name, params, position, patterns, editPattern, muted, bypassed = "bypass" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(Int.self, forKey: .id),
                  kind: try c.decode(MachineKind.self, forKey: .kind),
                  name: try c.decodeIfPresent(String.self, forKey: .name),
                  params: try c.decodeIfPresent([Float].self, forKey: .params),
                  position: try c.decodeIfPresent(Point.self, forKey: .position) ?? Point(400, 300),
                  patterns: try c.decodeIfPresent([EffectPattern].self, forKey: .patterns) ?? [],
                  editPattern: try c.decodeIfPresent(Int.self, forKey: .editPattern) ?? 0,
                  muted: try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false,
                  bypassed: try c.decodeIfPresent(Bool.self, forKey: .bypassed) ?? false)
    }
}

/// Der Signalgraph: welche Maschine wohin klingt.
public struct Graph: Codable, Equatable, Sendable {
    public var effects: [EffectMachine]
    public var connections: [Connection]
    public var trackPositions: [Point]
    public var masterPosition: Point
    public var masterVolume: Float
    /// Modulatoren (LFOs), die Regler anderer Maschinen bewegen
    public var lfos: [LFO]

    public init(effects: [EffectMachine] = [], connections: [Connection] = [],
                trackPositions: [Point]? = nil, masterPosition: Point = Point(960, 270),
                masterVolume: Float = MasterVolume.defaultValue, lfos: [LFO] = []) {
        var seenLFO = Set<Int>()
        self.lfos = lfos.filter { (0..<maxLFOs).contains($0.id) && seenLFO.insert($0.id).inserted }
        // Doppelte Slots verwerfen
        var seen = Set<Int>()
        self.effects = effects.filter { (0..<maxEffects).contains($0.id) && seen.insert($0.id).inserted }
        self.trackPositions = (0..<maxTracks).map { t in
            if let p = trackPositions, t < p.count { return p[t] }
            return Self.defaultTrackPosition(t)
        }
        self.masterPosition = masterPosition
        self.masterVolume = masterVolume.clamped(to: 0...1)
        self.connections = []
        for c in connections where canConnect(c.from, c.to) {
            self.connections.append(c)
        }
    }

    static func defaultTrackPosition(_ t: Int) -> Point { Point(110, 50 + Double(t) * 62) }

    public func effect(_ slot: Int) -> EffectMachine? { effects.first { $0.id == slot } }
    public func effectIndex(_ slot: Int) -> Int? { effects.firstIndex { $0.id == slot } }

    public func lfo(_ slot: Int) -> LFO? { lfos.first { $0.id == slot } }
    public func lfoIndex(_ slot: Int) -> Int? { lfos.firstIndex { $0.id == slot } }

    public var freeLFOSlot: Int? {
        let used = Set(lfos.map(\.id))
        return (0..<maxLFOs).first { !used.contains($0) }
    }

    public var nodes: [NodeID] {
        (0..<maxTracks).map(NodeID.track) + effects.map { .effect($0.id) } + [.master] + lfos.map { .lfo($0.id) }
    }

    public func exists(_ node: NodeID) -> Bool {
        switch node {
        case .track(let t): (0..<maxTracks).contains(t)
        case .master: true
        case .effect(let s): effect(s) != nil
        case .lfo(let i): lfo(i) != nil
        }
    }

    public func position(of node: NodeID) -> Point {
        switch node {
        case .track(let t): trackPositions[t]
        case .master: masterPosition
        case .effect(let s): effect(s)?.position ?? Point(0, 0)
        case .lfo(let i): lfo(i)?.position ?? Point(0, 0)
        }
    }

    public mutating func setPosition(_ p: Point, of node: NodeID) {
        switch node {
        case .track(let t): trackPositions[t] = p
        case .master: masterPosition = p
        case .effect(let s): if let i = effectIndex(s) { effects[i].position = p }
        case .lfo(let s): if let i = lfoIndex(s) { lfos[i].position = p }
        }
    }

    public func connectionIndex(_ from: NodeID, _ to: NodeID) -> Int? {
        connections.firstIndex { $0.from == from && $0.to == to }
    }

    public func inputs(of node: NodeID) -> [Connection] { connections.filter { $0.to == node } }
    public func outputs(of node: NodeID) -> [Connection] { connections.filter { $0.from == node } }

    public var freeSlot: Int? {
        let used = Set(effects.map(\.id))
        return (0..<maxEffects).first { !used.contains($0) }
    }

    /// Erlaubt? Keine Doppelten, keine Kreise, Spuren haben keine Eingänge, Master keinen Ausgang.
    public func canConnect(_ from: NodeID, _ to: NodeID) -> Bool {
        guard from != to, from.canOutput, to.canInput, exists(from), exists(to),
              connectionIndex(from, to) == nil, connections.count < maxConnections
        else { return false }
        return !reaches(from: to, target: from)
    }

    private func reaches(from start: NodeID, target: NodeID) -> Bool {
        var stack = [start]
        var seen = Set<NodeID>()
        while let n = stack.popLast() {
            if n == target { return true }
            guard seen.insert(n).inserted else { continue }
            stack.append(contentsOf: outputs(of: n).map(\.to))
        }
        return false
    }

    var coreConnections: [MKConnection] {
        connections.map { MKConnection(from: $0.from.coreIndex, to: $0.to.coreIndex, gain: $0.gain) }
    }

    /// Standard-Verkabelung: Spuren → Stutter → Crush → Filter → Master, plus Delay als Send.
    public static func standard(sends: [Float], stutterChance: Float = 0,
                                effectParams: [MachineKind: [Float]] = [:],
                                delayReturn: Float = 0.35, masterVolume: Float = MasterVolume.defaultValue) -> Graph {
        let stutter = EffectMachine(id: 0, kind: .stutter,
                                    params: effectParams[.stutter] ?? [0, stutterChance, 0.5, 0],
                                    position: Point(360, 230))
        let crush = EffectMachine(id: 1, kind: .crush, params: effectParams[.crush], position: Point(560, 230))
        let filter = EffectMachine(id: 2, kind: .filter, params: effectParams[.filter], position: Point(760, 230))
        let delay = EffectMachine(id: 3, kind: .delay, params: effectParams[.delay] ?? [0.45, 0.4, 0, 1],
                                  position: Point(360, 470))
        var connections: [Connection] = []
        for t in 0..<maxTracks {
            connections.append(Connection(.track(t), .effect(0)))
            let send = t < sends.count ? sends[t] : 0
            if send > 0 { connections.append(Connection(.track(t), .effect(3), gain: send)) }
        }
        connections += [
            Connection(.effect(3), .effect(0), gain: delayReturn),
            Connection(.effect(0), .effect(1)),
            Connection(.effect(1), .effect(2)),
            Connection(.effect(2), .master),
        ]
        return Graph(effects: [stutter, crush, filter, delay], connections: connections, masterVolume: masterVolume)
    }

    enum CodingKeys: String, CodingKey { case effects, connections, trackPositions, masterPosition, masterVolume, lfos }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(effects: try c.decodeIfPresent([EffectMachine].self, forKey: .effects) ?? [],
                  connections: try c.decodeIfPresent([Connection].self, forKey: .connections) ?? [],
                  trackPositions: try c.decodeIfPresent([Point].self, forKey: .trackPositions),
                  masterPosition: try c.decodeIfPresent(Point.self, forKey: .masterPosition) ?? Point(960, 270),
                  masterVolume: try c.decodeIfPresent(Float.self, forKey: .masterVolume) ?? MasterVolume.defaultValue,
                  lfos: (try? c.decodeIfPresent([LFO].self, forKey: .lfos)) ?? [])
    }
}
