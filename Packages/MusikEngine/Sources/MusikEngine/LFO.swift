import DSPCore
import Foundation

public let maxLFOs = Int(MK_MAX_LFOS)
public let maxLFOTargets = Int(MK_MAX_LFO_TARGETS)

/// Kurvenform eines LFO
public enum LFOShape: Int, CaseIterable, Codable, Sendable, Identifiable {
    case sine, triangle, rampUp, rampDown, square, random, smooth

    public var id: Int { rawValue }

    public var name: String {
        switch self {
        case .sine: "Sinus"
        case .triangle: "Dreieck"
        case .rampUp: "Säge auf"
        case .rampDown: "Säge ab"
        case .square: "Rechteck"
        case .random: "Zufall"
        case .smooth: "Zufall weich"
        }
    }

    public var help: String {
        switch self {
        case .sine: "Gleichmäßiges Auf und Ab – Wah, Tremolo, Vibrato"
        case .triangle: "Auf und Ab mit geraden Flanken"
        case .rampUp: "Steigt langsam an und springt zurück – anschwellende Filter"
        case .rampDown: "Springt hoch und fällt ab – wie eine Hüllkurve"
        case .square: "Springt zwischen zwei Werten hin und her"
        case .random: "Springt in jedem Zyklus auf einen neuen Zufallswert (Sample & Hold) – glitchig"
        case .smooth: "Gleitet zu immer neuen Zufallswerten – lebendig, nie gleich"
        }
    }

    /// Wert -1…1 an Phase 0…1 (für die Anzeige; Zufall als feste Beispielwerte)
    public func sample(_ p: Double) -> Double {
        let p = p - floor(p)
        switch self {
        case .sine: return sin(p * 2 * .pi)
        case .triangle: return p < 0.5 ? -1 + 4 * p : 3 - 4 * p
        case .rampUp: return 2 * p - 1
        case .rampDown: return 1 - 2 * p
        case .square: return p < 0.5 ? 1 : -1
        case .random, .smooth:
            let steps: [Double] = [0.6, -0.4, 0.9, -0.8, 0.1, 0.5, -0.9, 0.3]
            let x = p * Double(steps.count)
            let i = Int(x) % steps.count
            if self == .random { return steps[i] }
            let t = 0.5 - 0.5 * cos((x - floor(x)) * .pi)
            let prev = steps[(i + steps.count - 1) % steps.count]
            return prev + (steps[i] - prev) * t
        }
    }
}

/// Reglergruppe eines LFO-Ziels (gleiche Nummern wie MK_SPACE_* im Kern)
public enum ModSpace: Int, Codable, Sendable, CaseIterable {
    /// Spur-Regler: FM-Drum-Klang bzw. Pegel/Panorama/Drive bei allen Generatoren
    case voice, slicer, bass, poly, effect, speech, brass, wave, phys, grain, sampler, drone, chip, strings, robo

    /// Pegel, Drive, Panorama gelten bei jedem Generator
    static let mixParams: [TrackParam] = [.level, .pan, .drive]
}

/// Ein Regler, den ein LFO bewegt
public struct LFOTarget: Codable, Equatable, Hashable, Sendable {
    public var node: NodeID
    public var space: ModSpace
    public var param: Int
    /// -1…1: 1 = der Regler läuft über den ganzen Bereich, negativ = gegenläufig
    public var depth: Float

    public init(node: NodeID, space: ModSpace, param: Int, depth: Float = 0.5) {
        self.node = node
        self.space = space
        self.param = param
        self.depth = depth.clamped(to: -1...1)
    }
}

/// Modulator-Maschine: schwingt langsam und bewegt Regler anderer Maschinen (wie die LFO-Maschinen in Buzz).
public struct LFO: Codable, Equatable, Sendable, Identifiable {
    public var id: Int  // Slot 0…15
    public var name: String
    public var shape: LFOShape
    /// true = Tempo im Takt (Sechzehntel), false = frei in Hz
    public var sync: Bool
    /// normiert 0…1
    public var rate: Float
    /// Startphase 0…1
    public var phase: Float
    public var muted: Bool
    public var position: Point
    public var targets: [LFOTarget]

    public init(id: Int, name: String = "LFO", shape: LFOShape = .sine, sync: Bool = true,
                rate: Float = LFO.syncRate(rows: 16), phase: Float = 0, muted: Bool = false,
                position: Point, targets: [LFOTarget] = []) {
        self.id = id
        self.name = name
        self.shape = shape
        self.sync = sync
        self.rate = rate.clamped(to: 0...1)
        self.phase = phase.clamped(to: 0...1)
        self.muted = muted
        self.position = position
        self.targets = Array(targets.prefix(maxLFOTargets))
    }

    // MARK: Tempo

    public static var syncOptionCount: Int { Int(mk_lfo_sync_option_count()) }

    /// Normierter Wert für eine Periode in Rows (nächste verfügbare Stufe)
    public static func syncRate(rows: Int) -> Float {
        let n = syncOptionCount
        let best = (0..<n).min { a, b in
            abs(Int(mk_lfo_sync_rows(Float(a) / Float(n - 1))) - rows) < abs(Int(mk_lfo_sync_rows(Float(b) / Float(n - 1))) - rows)
        } ?? 0
        return Float(best) / Float(n - 1)
    }

    public var periodRows: Int { Int(mk_lfo_sync_rows(rate)) }
    public var hertz: Float { mk_lfo_rate_hz(rate) }

    public var rateText: String { Self.rateText(sync: sync, rate: rate) }

    public static func rateText(sync: Bool, rate: Float) -> String {
        guard sync else {
            let hz = mk_lfo_rate_hz(rate)
            if hz < 1 { return String(format: "%.1f s", 1 / hz) }
            return String(format: hz < 10 ? "%.2f Hz" : "%.1f Hz", hz)
        }
        let rows = Int(mk_lfo_sync_rows(rate))
        switch rows {
        case 16: return "1 Takt"
        case 24: return "1½ Takte"
        case let r where r % 16 == 0: return "\(r / 16) Takte"
        default:
            // Bruch von ganzen Noten, gekürzt (1/16, 3/16, 1/8 …)
            var num = rows, den = 16
            while num % 2 == 0 && den % 2 == 0 { num /= 2; den /= 2 }
            return "\(num)/\(den)"
        }
    }

    public var summary: String { "\(shape.name) · \(rateText)" }

    enum CodingKeys: String, CodingKey { case id, name, shape, sync, rate, phase, muted, position, targets }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(Int.self, forKey: .id),
                  name: try c.decodeIfPresent(String.self, forKey: .name) ?? "LFO",
                  shape: (try? c.decodeIfPresent(LFOShape.self, forKey: .shape)) ?? .sine,
                  sync: try c.decodeIfPresent(Bool.self, forKey: .sync) ?? true,
                  rate: try c.decodeIfPresent(Float.self, forKey: .rate) ?? LFO.syncRate(rows: 16),
                  phase: try c.decodeIfPresent(Float.self, forKey: .phase) ?? 0,
                  muted: try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false,
                  position: try c.decodeIfPresent(Point.self, forKey: .position) ?? Point(400, 500),
                  targets: (try? c.decodeIfPresent([LFOTarget].self, forKey: .targets)) ?? [])
    }

    /// Für den Kern: nur Ziele, die es noch gibt
    func core(in graph: Graph) -> MKLfo {
        var lfo = MKLfo()
        lfo.shape = Int32(shape.rawValue)
        lfo.sync = sync ? 1 : 0
        lfo.rate = rate
        lfo.phase = phase
        lfo.on = muted ? 0 : 1
        var list: [MKLfoTarget] = []
        for t in targets where graph.exists(t.node) {
            switch t.node {
            case .track(let i):
                guard t.space != .effect else { continue }
                list.append(MKLfoTarget(space: Int32(t.space.rawValue), index: Int32(i), param: Int32(t.param), depth: t.depth))
            case .effect(let s):
                guard t.space == .effect else { continue }
                list.append(MKLfoTarget(space: Int32(MK_SPACE_EFFECT.rawValue), index: Int32(s), param: Int32(t.param), depth: t.depth))
            default: continue
            }
        }
        lfo.targetCount = Int32(min(list.count, maxLFOTargets))
        withUnsafeMutableBytes(of: &lfo.targets) { raw in
            let buf = raw.bindMemory(to: MKLfoTarget.self)
            for (i, t) in list.prefix(maxLFOTargets).enumerated() { buf[i] = t }
        }
        return lfo
    }
}
