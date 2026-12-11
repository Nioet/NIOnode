import DSPCore
import Foundation

public let maxPatterns = Int(MK_MAX_PATTERNS)
public let maxBars = Int(MK_MAX_BARS)
/// Spuren im Arrangement: erst die 8 Instrument-Spuren, dann eine je Effekt-Slot
public let songLaneCount = maxTracks + maxEffects

/// Spur im Arrangement für einen Effekt-Slot
public func effectLane(_ slot: Int) -> Int { maxTracks + slot }
/// Effekt-Slot einer Arrangement-Spur (nil = Instrument-Spur)
public func effectSlot(lane: Int) -> Int? { lane >= maxTracks ? lane - maxTracks : nil }

/// Loop: jede Spur wiederholt ihr gerade bearbeitetes Pattern. Song: das Arrangement bestimmt den Ablauf.
public enum PlayMode: String, CaseIterable, Codable, Sendable {
    case loop, song

    public var title: String {
        switch self {
        case .loop: "Loop"
        case .song: "Song"
        }
    }
}

/// Ein Block im Arrangement (wie eine Region in Logic): ab `bar` spielt die Spur `length` Takte lang
/// das Pattern `pattern` in Schleife – das Pattern beginnt am Anfang der Region von vorn.
public struct SongRegion: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var bar: Int
    public var length: Int
    public var pattern: Int

    public init(id: UUID = UUID(), bar: Int, length: Int, pattern: Int) {
        self.id = id
        self.bar = bar
        self.length = max(1, length)
        self.pattern = pattern
    }

    /// Erster Takt nach der Region
    public var end: Int { bar + length }

    public func contains(bar b: Int) -> Bool { b >= bar && b < end }

    enum CodingKeys: String, CodingKey { case id, bar, length, pattern }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
                  bar: try c.decode(Int.self, forKey: .bar),
                  length: try c.decodeIfPresent(Int.self, forKey: .length) ?? 1,
                  pattern: try c.decode(Int.self, forKey: .pattern))
    }
}

/// Tempowechsel im Song
public struct TempoMark: Codable, Equatable, Hashable, Sendable {
    public var bar: Int
    public var bpm: Float
    public init(bar: Int, bpm: Float) { self.bar = bar; self.bpm = bpm }
}

/// Das Arrangement: je Spur eine Reihe von Regionen, die sich nicht überlappen.
public struct Song: Codable, Equatable, Sendable {
    /// Je Spur nach Takt sortiert, ohne Überlappung. Index 0..<maxTracks = Instrumente, danach Effekt-Slots
    /// (siehe `effectLane`); alle Funktionen mit `track:` nehmen beides.
    public private(set) var tracks: [[SongRegion]]
    public var loopStart: Int
    public var loopEnd: Int
    /// Tempowechsel: ab diesem Takt gilt dieses Tempo (vor dem ersten gilt das Grundtempo)
    public private(set) var tempo: [TempoMark] = []

    public init(tracks: [[SongRegion]]? = nil, loopStart: Int = 0, loopEnd: Int = 8) {
        let start = loopStart.clamped(to: 0...(maxBars - 1))
        let end = loopEnd.clamped(to: (start + 1)...maxBars)
        let given = tracks ?? []
        self.tracks = (0..<songLaneCount).map { t in
            if t < given.count { return Self.normalized(given[t]) }
            // Neue Instrument-Spur spielt Pattern 00 im Loop; Effekt-Spuren starten leer
            return t < maxTracks ? [SongRegion(bar: 0, length: max(1, end), pattern: 0)] : []
        }
        self.loopStart = start
        self.loopEnd = end
    }

    /// Sortiert, schneidet auf den gültigen Bereich zu und löst Überlappungen auf (spätere Regionen gewinnen).
    private static func normalized(_ regions: [SongRegion]) -> [SongRegion] {
        var result: [SongRegion] = []
        for r in regions {
            var r = r
            guard r.bar < maxBars, r.end > 0, (0..<maxPatterns).contains(r.pattern) else { continue }
            let start = max(0, r.bar), end = min(maxBars, r.end)
            r.bar = start
            r.length = end - start
            result = carve(result, start: start, end: end)
            result.append(r)
        }
        return result.sorted { $0.bar < $1.bar }
    }

    /// Entfernt den Bereich [start, end) aus den Regionen (kürzt, teilt oder löscht sie).
    private static func carve(_ regions: [SongRegion], start: Int, end: Int) -> [SongRegion] {
        var out: [SongRegion] = []
        for r in regions {
            if r.end <= start || r.bar >= end {
                out.append(r)
                continue
            }
            if r.bar < start {
                var left = r
                left.length = start - r.bar
                out.append(left)
            }
            if r.end > end {
                // Der rechte Rest spielt das Pattern weiter, als wäre nichts passiert:
                // als eigene Region beginnt es aber neu – das ist bei Logic genauso.
                out.append(SongRegion(bar: end, length: r.end - end, pattern: r.pattern))
            }
        }
        return out
    }

    // MARK: Tempo

    /// Tempowechsel ab `bar` setzen (ersetzt einen vorhandenen am selben Takt)
    public mutating func setTempo(bar: Int, bpm: Float) {
        guard (0..<maxBars).contains(bar) else { return }
        tempo.removeAll { $0.bar == bar }
        tempo.append(TempoMark(bar: bar, bpm: bpm.clamped(to: 20...400)))
        tempo.sort { $0.bar < $1.bar }
    }

    public mutating func removeTempo(bar: Int) { tempo.removeAll { $0.bar == bar } }

    /// Tempo, das in Takt `bar` gilt (nil = Grundtempo)
    public func tempo(at bar: Int) -> Float? { tempo.last { $0.bar <= bar }?.bpm }

    /// Je Takt das geltende Tempo, 0 = Grundtempo (für die Engine)
    public var tempoMap: [Float] { (0..<maxBars).map { tempo(at: $0) ?? 0 } }

    // MARK: Abfragen

    public func region(track: Int, id: UUID) -> SongRegion? {
        tracks[track].first { $0.id == id }
    }

    public func region(track: Int, at bar: Int) -> SongRegion? {
        tracks[track].first { $0.contains(bar: bar) }
    }

    /// Was spielt die Spur in diesem Takt? (Pattern, Starttakt der Region) oder nil = still.
    public func active(track: Int, bar: Int) -> (pattern: Int, startBar: Int)? {
        region(track: track, at: bar).map { ($0.pattern, $0.bar) }
    }

    /// Erster Takt nach der letzten Region
    public var lastBar: Int { tracks.compactMap { $0.last?.end }.max() ?? 0 }

    // MARK: Bearbeiten

    /// Setzt eine Region ein (oder ersetzt die mit gleicher ID); was darunter liegt, wird gekürzt.
    @discardableResult
    public mutating func place(track: Int, _ region: SongRegion) -> SongRegion? {
        var r = region
        let start = r.bar.clamped(to: 0...(maxBars - 1))
        r.bar = start
        r.length = min(r.length, maxBars - start)
        guard r.length >= 1, (0..<maxPatterns).contains(r.pattern) else { return nil }
        var rest = tracks[track].filter { $0.id != r.id }
        rest = Self.carve(rest, start: r.bar, end: r.end)
        rest.append(r)
        tracks[track] = rest.sorted { $0.bar < $1.bar }
        return r
    }

    /// Platz machen statt überschreiben: Regionen, die `region` überdecken würde, weichen aus –
    /// die mit der Mitte links davon nach links, die anderen nach rechts; Nachbarn werden mitgeschoben.
    /// Liefert die übrigen Regionen der Spur an ihren neuen Plätzen (ohne `region` selbst).
    public func makingRoom(track: Int, for region: SongRegion) -> [SongRegion] {
        let others = tracks[track].filter { $0.id != region.id }
        let mid = region.bar * 2 + region.length
        var left = others.filter { $0.bar * 2 + $0.length < mid }.sorted { $0.bar > $1.bar }
        var right = others.filter { $0.bar * 2 + $0.length >= mid }
        var moved: [SongRegion] = []
        var cursor = region.bar
        for var r in left {
            if r.end > cursor { r.bar = cursor - r.length }
            if r.bar < 0 {
                // Links ist kein Platz (Songanfang): wer im Weg liegt, weicht stattdessen nach rechts aus
                right += left.filter { $0.end > region.bar }
                left = left.filter { $0.end <= region.bar }
                moved = left
                break
            }
            cursor = r.bar
            moved.append(r)
        }
        var out = moved
        cursor = region.end
        for var r in right.sorted(by: { $0.bar < $1.bar }) {
            if r.bar < cursor { r.bar = cursor }
            guard r.bar < maxBars else { continue }
            r.length = min(r.length, maxBars - r.bar)
            cursor = r.end
            out.append(r)
        }
        return out.sorted { $0.bar < $1.bar }
    }

    /// Setzt eine Region ein; was im Weg liegt, rückt zur Seite (siehe `makingRoom`).
    @discardableResult
    public mutating func placeMakingRoom(track: Int, _ region: SongRegion) -> SongRegion? {
        var r = region
        r.bar = r.bar.clamped(to: 0...(maxBars - 1))
        r.length = min(r.length, maxBars - r.bar)
        guard r.length >= 1, (0..<maxPatterns).contains(r.pattern) else { return nil }
        tracks[track] = (makingRoom(track: track, for: r) + [r]).sorted { $0.bar < $1.bar }
        return r
    }

    public mutating func remove(track: Int, id: UUID) {
        tracks[track].removeAll { $0.id == id }
    }

    public mutating func removeAll(track: Int) {
        tracks[track] = []
    }

    public mutating func setLoop(start: Int, end: Int) {
        loopStart = start.clamped(to: 0...(maxBars - 1))
        loopEnd = end.clamped(to: (loopStart + 1)...maxBars)
    }

    /// Für den Kern: je Takt das Pattern (-1 = still) und der Starttakt der Region.
    func resolved(track: Int) -> (patterns: [Int16], starts: [Int16]) {
        var patterns = [Int16](repeating: -1, count: maxBars)
        var starts = [Int16](repeating: 0, count: maxBars)
        for r in tracks[track] {
            for bar in r.bar..<min(maxBars, r.end) {
                patterns[bar] = Int16(r.pattern)
                starts[bar] = Int16(r.bar)
            }
        }
        return (patterns, starts)
    }

    /// Pattern gelöscht: Regionen darauf verschwinden, höhere Nummern rücken nach.
    mutating func patternRemoved(track: Int, index: Int) {
        tracks[track] = tracks[track].compactMap { r in
            if r.pattern == index { return nil }
            var r = r
            if r.pattern > index { r.pattern -= 1 }
            return r
        }
    }

    // MARK: Speichern (v3 hatte „Einträge“ ohne Länge – werden in Regionen umgerechnet)

    enum CodingKeys: String, CodingKey { case regions, tracks, loopStart, loopEnd, instruments, tempo }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let start = try c.decodeIfPresent(Int.self, forKey: .loopStart) ?? 0
        let end = try c.decodeIfPresent(Int.self, forKey: .loopEnd) ?? 8
        if let regions = try c.decodeIfPresent([[SongRegion]].self, forKey: .regions) {
            // Ältere Dateien hatten 8 Instrument-Spuren; danach folgten die Effekt-Spuren
            let saved = try c.decodeIfPresent(Int.self, forKey: .instruments) ?? 8
            let lanes: [[SongRegion]]? = saved == maxTracks ? regions : (0..<songLaneCount).map { lane in
                let source = lane < maxTracks ? (lane < saved ? lane : nil) : saved + (lane - maxTracks)
                guard let source, source < regions.count else { return lane < maxTracks ? [] : [] }
                return regions[source]
            }
            self.init(tracks: lanes, loopStart: start, loopEnd: end)
        } else if let entries = try c.decodeIfPresent([[LegacyEntry]].self, forKey: .tracks) {
            self.init(tracks: entries.map { Self.regions(from: $0, loopEnd: end) }, loopStart: start, loopEnd: end)
        } else {
            self.init(loopStart: start, loopEnd: end)
        }
        for m in (try? c.decodeIfPresent([TempoMark].self, forKey: .tempo)) ?? [] { setTempo(bar: m.bar, bpm: m.bpm) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tracks, forKey: .regions)
        try c.encode(maxTracks, forKey: .instruments)
        if !tempo.isEmpty { try c.encode(tempo, forKey: .tempo) }
        try c.encode(loopStart, forKey: .loopStart)
        try c.encode(loopEnd, forKey: .loopEnd)
    }

    struct LegacyEntry: Codable { var bar: Int; var pattern: Int }

    /// Alter Eintrag lief bis zum nächsten Eintrag (bzw. endlos) – das letzte bekommt den Rest des Loops.
    static func regions(from entries: [LegacyEntry], loopEnd: Int) -> [SongRegion] {
        let sorted = entries.sorted { $0.bar < $1.bar }
        var out: [SongRegion] = []
        for (i, e) in sorted.enumerated() where e.pattern >= 0 {
            let next = i + 1 < sorted.count ? sorted[i + 1].bar : max(loopEnd, e.bar + 4)
            out.append(SongRegion(bar: e.bar, length: max(1, next - e.bar), pattern: e.pattern))
        }
        return out
    }
}

extension Int {
    /// Pattern-Nummer wie in Buzz: zweistellig hex
    public var patternName: String { String(format: "%02X", self) }
}
