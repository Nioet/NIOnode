import DSPCore
import Foundation
import Observation

/// Laufende Anzeigewerte aus dem Audio-Kern (Pegel, Playheads, aktive Scheiben).
/// Wird von der Session ca. 30× pro Sekunde aktualisiert – nur geänderte Werte lösen ein Neuzeichnen aus.
@MainActor
@Observable
public final class LiveState {
    /// Pegel je Graph-Knoten (Index = NodeID.coreIndex), auf 1/100 gerundet
    public private(set) var peaks = [Float](repeating: 0, count: Int(MK_NODE_COUNT))
    /// Abspielzeile je Spur, -1 = gestoppt
    public private(set) var positions = [Int](repeating: -1, count: maxTracks)
    /// Effekt-Slot gerade aktiv (z. B. Stutter wiederholt)
    public private(set) var effectActive = [Bool](repeating: false, count: maxEffects)
    /// Klingende Slicer-Scheibe je Spur, -1 = keine
    public private(set) var slices = [Int](repeating: -1, count: maxTracks)
    /// Gerade spielendes Pattern je Spur, -1 = still/gestoppt
    public private(set) var playingPatterns = [Int](repeating: -1, count: maxTracks)
    /// Zeile und Pattern der Effekt-Patterns je Slot, -1 = steht
    public private(set) var effectPositions = [Int](repeating: -1, count: maxEffects)
    public private(set) var effectPatterns = [Int](repeating: -1, count: maxEffects)
    /// Live-Werte der Effekt-Regler, solange ein Effekt-Pattern sie setzt (nil = Grundwert gilt)
    public private(set) var effectValues = [[Float?]](repeating: [], count: maxEffects)
    /// Ausgang je LFO (-1…1), auf 1/50 gerundet
    public private(set) var lfoValues = [Float](repeating: 0, count: maxLFOs)
    /// Vom LFO bewegte Spur-Regler: [Spur][Gruppe][Regler] (nil = Grundwert gilt)
    public private(set) var trackMods = [[[Float?]]](repeating: [], count: maxTracks)
    /// Song-Zeile (16 je Takt), -1 außerhalb des Song-Modus
    public private(set) var songRow = -1

    public init() {}

    public func peak(_ node: NodeID) -> Float { node.isAudio ? peaks[Int(node.coreIndex)] : 0 }
    public func lfoValue(_ slot: Int) -> Float { lfoValues[safe: slot] ?? 0 }
    /// Aktueller Wert eines Spur-Reglers, falls ein LFO ihn gerade bewegt
    public func trackMod(track: Int, space: ModSpace, param: Int) -> Float? {
        guard let spaces = trackMods[safe: track], let row = spaces[safe: space.rawValue], let v = row[safe: param] else { return nil }
        return v
    }
    /// Aktueller Live-Wert eines Effekt-Reglers, falls ein Effekt-Pattern ihn gerade steuert
    public func effectValue(slot: Int, param: Int) -> Float? {
        guard let row = effectValues[safe: slot], let v = row[safe: param] else { return nil }
        return v
    }
    public var masterPeak: Float { peaks[Int(MK_NODE_MASTER)] }

    func update(from core: CoreHandle) {
        let p = core.allPeaks().map { ($0 * 100).rounded() / 100 }
        if p != peaks { peaks = p }
        let pos = (0..<maxTracks).map { core.position(track: $0) }
        if pos != positions { positions = pos }
        let fx = (0..<maxEffects).map { core.effectActive(slot: $0) }
        if fx != effectActive { effectActive = fx }
        let sl = (0..<maxTracks).map { core.playingSlice(track: $0) }
        if sl != slices { slices = sl }
        let pp = (0..<maxTracks).map { core.playingPattern(track: $0) }
        if pp != playingPatterns { playingPatterns = pp }
        let ep = (0..<maxEffects).map { core.effectPosition(slot: $0) }
        if ep != effectPositions { effectPositions = ep }
        let epp = (0..<maxEffects).map { core.effectPlayingPattern(slot: $0) }
        if epp != effectPatterns { effectPatterns = epp }
        let ev = (0..<maxEffects).map { slot in
            core.effectLive(slot: slot).map { $0.map { ($0 * 1000).rounded() / 1000 } }
        }
        if ev != effectValues { effectValues = ev }
        let lv = (0..<maxLFOs).map { (core.lfoValue(slot: $0) * 50).rounded() / 50 }
        if lv != lfoValues { lfoValues = lv }
        let tm = (0..<maxTracks).map { t in
            ModSpace.allCases.map { sp -> [Float?] in
                guard sp != .effect else { return [] }
                return core.trackMod(track: t, space: sp).map { $0.map { ($0 * 1000).rounded() / 1000 } }
            }
        }
        if tm != trackMods { trackMods = tm }
        let row = Int(core.songRow)
        if row != songRow { songRow = row }
    }
}
