import Foundation
import Observation

/// Zentrale Arbeitsumgebung: hält den Projektzustand, schickt jede Änderung an den
/// Audio-Kern, verwaltet Undo/Redo, Cursor und automatisches Speichern.
@MainActor
@Observable
public final class Session {
    // Projektzustand – bewusst in getrennten Properties, damit SwiftUI nur neu zeichnet, was sich ändert.
    public private(set) var banks: [[TrackPattern]]
    public private(set) var editPatterns: [Int]
    public private(set) var song: Song
    public private(set) var playMode: PlayMode
    public private(set) var voices: [Voice]
    public private(set) var graph: Graph
    /// Anzeige-Reihenfolge der Spuren und ihre Gruppen
    public private(set) var trackOrder: [Int] = Array(0..<maxTracks)
    public private(set) var trackGroups: [TrackGroup] = []
    public private(set) var bpm: Float
    public private(set) var swing: Float

    public private(set) var isPlaying = false
    public private(set) var canUndo = false
    public private(set) var canRedo = false
    public var audioError: String?

    // Tracker-Cursor; die Cursor-Spur ist zugleich die ausgewählte Spur im Inspector.
    public private(set) var cursorTrack = 0
    public private(set) var cursorRow = 0
    public private(set) var cursorField = 0
    public var editStep = 1
    /// Blockauswahl im Pattern: Ecke, an der Shift+Pfeil/Ziehen begann (die andere Ecke ist der Cursor)
    public var blockAnchor: TrackerSpot?
    /// Zwischenablage für Pattern-Blöcke (Spalten × Zeilen)
    public var patternClip: PatternClip?
    /// Oktave für die Noteneingabe per Tastatur (C-2 = Grundton des Bass-Synths)
    public var editOctave = 2
    /// Regler schreiben Schritt-Werte in die Zeile unter dem Cursor statt in die Spur
    public var stepEditing = false

    /// Pattern-Editor oder Maschinen-Ansicht
    public var workspace: Workspace = .pattern
    /// Im Pattern-Editor: Spuren oder Effekte
    public var patternArea: PatternArea = .tracks
    /// Cursor im Effekt-Tracker (Maschine, Regler, Zeile)
    public var effectCursor = EffectCursor()
    /// Pegel, Playheads usw. für die Anzeige
    @ObservationIgnored public let live = LiveState()
    public private(set) var machineSelection: MachineSelection?
    /// Ausgewählte Region im Arrangement
    public private(set) var songSelection: SongSelection?
    /// Startposition (Takt) im Song – dort beginnt die Wiedergabe
    public private(set) var songPosition = 0
    /// Datei, in die „Sichern“ schreibt (nil = noch nie gesichert)
    public var documentURL: URL?

    /// Die gerade bearbeiteten Patterns, eins je Spur.
    public var patterns: [TrackPattern] { (0..<maxTracks).map { banks[$0][editPatterns[$0]] } }

    @ObservationIgnored public let audio: AudioEngine?
    @ObservationIgnored private var undoStack: [Project] = []
    @ObservationIgnored private var redoStack: [Project] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastBar: Int64 = -1
    @ObservationIgnored private var autosaveItem: DispatchWorkItem?
    @ObservationIgnored private let autosaveURL: URL?
    @ObservationIgnored private var rng = SystemRandomNumberGenerator()

    public nonisolated static var defaultAutosaveURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Musikapp", isDirectory: true)  // alter Name bleibt: bestehende Sicherungen
            .appendingPathComponent("Autosave.json")
    }

    public init(audio: AudioEngine?, autosaveURL: URL? = Session.defaultAutosaveURL, project: Project? = nil) {
        let initial = project ?? autosaveURL.flatMap { try? Project.load(from: $0) } ?? Project.demo()
        banks = initial.banks
        editPatterns = initial.editPatterns
        song = initial.song
        songPosition = initial.song.loopStart
        playMode = initial.playMode
        voices = initial.voices
        graph = initial.graph
        trackOrder = initial.trackOrder
        trackGroups = initial.trackGroups
        bpm = initial.bpm
        swing = initial.swing
        self.audio = audio
        self.autosaveURL = autosaveURL

        if let audio {
            audio.core.load(initial)
            do {
                try audio.start()
            } catch {
                audioError = "Audio konnte nicht gestartet werden: \(error.localizedDescription)"
            }
            // .common: läuft auch weiter, während die Maus etwas zieht
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private var core: CoreHandle? { audio?.core }

    public var project: Project {
        Project(bpm: bpm, swing: swing, voices: voices, graph: graph,
                banks: banks, editPatterns: editPatterns, song: song, playMode: playMode,
                trackOrder: trackOrder, trackGroups: trackGroups)
    }

    // MARK: Transport

    public func togglePlay() { setPlaying(!isPlaying) }

    /// `fromBar`: im Song-Modus ab diesem Takt (sonst ab Loop-Start); startet neu, falls es schon läuft.
    public func setPlaying(_ on: Bool, fromBar: Int? = nil) {
        if on && isPlaying && fromBar != nil { core?.setPlaying(false) }
        if on { core?.setStartBar((fromBar ?? songPosition).clamped(to: 0...(maxBars - 1))) }
        isPlaying = on
        lastBar = -1
        core?.setPlaying(on)
    }

    public func setBPM(_ value: Float) {
        let v = value.clamped(to: 20...400)
        guard v != bpm else { return }
        bpm = v
        core?.setBPM(v)
        changed()
    }

    /// Hörbar (an, nicht stumm, kein anderes Solo) – ohne ein ganzes Projekt zu bauen
    public func isAudible(_ t: Int) -> Bool {
        let v = voices[t]
        let anySolo = voices.contains(where: \.solo)
        return v.enabled && !v.muted && (!anySolo || v.solo)
    }

    // MARK: Master: Tempo-Verlauf und Kanäle

    /// Tempowechsel im Song ab `bar` (ein Rückgängig-Schritt, außer `undoable: false` beim Weiterziehen)
    public func setTempoMark(bar: Int, bpm: Float, undoable: Bool = true) {
        if undoable { checkpoint() }
        song.setTempo(bar: bar, bpm: bpm)
        core?.setTempo(song)
        changed()
    }

    public func removeTempoMark(bar: Int) {
        guard song.tempo.contains(where: { $0.bar == bar }) else { return }
        checkpoint()
        song.removeTempo(bar: bar)
        core?.setTempo(song)
        changed()
    }

    /// Tempowechsel auf einen anderen Takt schieben
    public func moveTempoMark(from: Int, to: Int) {
        guard from != to, let m = song.tempo.first(where: { $0.bar == from }), (0..<maxBars).contains(to) else { return }
        checkpoint()
        song.removeTempo(bar: from)
        song.setTempo(bar: to, bpm: m.bpm)
        core?.setTempo(song)
        changed()
    }

    /// Tempo, das in diesem Takt gilt (Song-Verlauf, sonst Grundtempo)
    public func tempo(atBar bar: Int) -> Float { song.tempo(at: bar) ?? bpm }

    /// Kanal-Lautstärke (Mixer im Master); Rückgängig-Punkt setzt der Regler beim Anfassen
    public func setChannelVolume(track: Int, _ value: Float) {
        voices[track].volume = value.clamped(to: 0...1)
        core?.setTrackVolume(track: track, voices[track].volume)
        changed()
    }

    public func setSwing(_ value: Float) {
        swing = value.clamped(to: 0...1)
        core?.setSwing(swing)
        changed()
    }

    // MARK: Cursor

    public func setCursor(track: Int? = nil, row: Int? = nil, field: Int? = nil) {
        if let track { cursorTrack = track.clamped(to: 0...(maxTracks - 1)) }
        if let row { cursorRow = row }
        if let field { cursorField = field }
        clampCursor()
    }

    private func clampCursor() {
        if !voices[cursorTrack].enabled, let first = visibleTracks.first { cursorTrack = first }
        let len = patterns[cursorTrack].length
        if cursorRow >= len { cursorRow = len - 1 }
        if cursorRow < 0 { cursorRow = 0 }
    }

    // MARK: Pattern-Bearbeitung

    public func editCell(track: Int, row: Int, undoable: Bool = true, _ edit: (inout Cell) -> Void) {
        let old = patterns[track].cells[row]
        var cell = old
        edit(&cell)
        cell = cell.sanitized()
        guard cell != old else { return }
        if undoable { checkpoint() }
        banks[track][editPatterns[track]].cells[row] = cell
        core?.setCell(track: track, pattern: editPatterns[track], row: row, cell: cell)
        changed()
    }

    public func setLength(track: Int, _ length: Int, undoable: Bool = true) {
        let len = length.clamped(to: 1...maxRows)
        guard len != patterns[track].length else { return }
        if undoable { checkpoint() }
        banks[track][editPatterns[track]].length = len
        core?.setLength(track: track, pattern: editPatterns[track], length: len)
        clampCursor()
        changed()
    }

    public func setPattern(track: Int, _ pattern: TrackPattern, undoable: Bool = true) {
        guard pattern != patterns[track] else { return }
        if undoable { checkpoint() }
        banks[track][editPatterns[track]] = pattern
        core?.setPattern(track: track, index: editPatterns[track], pattern)
        clampCursor()
        changed()
    }

    public func euclid(track: Int, hits: Int, rotate: Int) {
        var p = patterns[track]
        Generators.applyEuclid(&p, hits: hits, rotate: rotate)
        setPattern(track: track, p)
    }

    public func mutate(track: Int, amount: Float) {
        var p = patterns[track]
        Generators.mutate(&p, amount: amount, using: &rng)
        setPattern(track: track, p)
    }

    public func mutateAll(amount: Float) {
        checkpoint()
        for t in 0..<maxTracks {
            var p = patterns[t]
            Generators.mutate(&p, amount: amount, using: &rng)
            setPattern(track: t, p, undoable: false)
        }
    }

    public func randomize(track: Int, density: Float = 0.35) {
        var p = patterns[track]
        Generators.randomize(&p, density: density, using: &rng)
        setPattern(track: track, p)
    }

    public func clear(track: Int) {
        setPattern(track: track, TrackPattern(length: patterns[track].length))
    }

    // MARK: Pattern-Bank

    /// Wählt das Pattern, das im Tracker bearbeitet (und im Loop-Modus gespielt) wird.
    /// `index == Anzahl` legt ein neues, leeres Pattern an.
    public func selectPattern(track: Int, _ index: Int) {
        let count = banks[track].count
        guard index >= 0, index <= count, index < maxPatterns else { return }
        if index == count {
            checkpoint()
            banks[track].append(TrackPattern(length: patterns[track].length))
            core?.setPattern(track: track, index: index, banks[track][index])
        }
        editPatterns[track] = index
        core?.setEditPattern(track: track, index)
        clampCursor()
        changed()
    }

    @discardableResult
    public func newPattern(track: Int) -> Int? {
        guard banks[track].count < maxPatterns else { return nil }
        selectPattern(track: track, banks[track].count)
        return editPatterns[track]
    }

    /// Kopiert das aktuelle Pattern ans Ende der Bank und wählt die Kopie.
    @discardableResult
    public func duplicatePattern(track: Int) -> Int? {
        guard banks[track].count < maxPatterns else { return nil }
        checkpoint()
        let index = banks[track].count
        banks[track].append(patterns[track])
        core?.setPattern(track: track, index: index, banks[track][index])
        editPatterns[track] = index
        core?.setEditPattern(track: track, index)
        changed()
        return index
    }

    /// Löscht das aktuelle Pattern; Song-Einträge darauf werden zu Stopps, höhere Nummern rücken nach.
    public func deletePattern(track: Int) {
        guard banks[track].count > 1 else { return }
        checkpoint()
        let index = editPatterns[track]
        banks[track].remove(at: index)
        song.patternRemoved(track: track, index: index)
        if let sel = songSelection, song.region(track: sel.track, id: sel.id) == nil { songSelection = nil }
        editPatterns[track] = max(0, index - 1)
        core?.setBank(track: track, banks[track])
        core?.setEditPattern(track: track, editPatterns[track])
        core?.setSongTrack(track, song)
        clampCursor()
        changed()
    }

    /// Anzahl gesetzter Noten (für Listen)
    public func noteCount(track: Int, pattern: Int) -> Int {
        let p = banks[track][pattern]
        return p.cells.prefix(p.length).filter(\.hasTrigger).count
    }

    // MARK: Song

    public func setPlayMode(_ mode: PlayMode) {
        guard mode != playMode else { return }
        playMode = mode
        core?.setPlayMode(mode)
        changed()
    }

    // MARK: Arrangement-Spuren (Instrumente 0...7, Effekte ab 8 – siehe `effectLane`)

    /// Wie viele Patterns eine Arrangement-Spur hat
    public func patternCount(lane: Int) -> Int {
        if let slot = effectSlot(lane: lane) { return graph.effect(slot)?.patterns.count ?? 0 }
        return banks[lane].count
    }

    public func patternLimit(lane: Int) -> Int { effectSlot(lane: lane) == nil ? maxPatterns : maxEffectPatterns }

    /// Das gerade bearbeitete Pattern der Spur
    public func editPattern(lane: Int) -> Int {
        if let slot = effectSlot(lane: lane) { return graph.effect(slot)?.editPattern ?? 0 }
        return editPatterns[lane]
    }

    /// Angezeigte Arrangement-Spuren: alle Instrumente, dann die vorhandenen Effekt-Maschinen
    public var songLanes: [Int] { visibleTracks + graph.effects.map(\.id).sorted().map(effectLane) }

    /// Kästen in der Maschinen-Ansicht (ohne gelöschte Generatoren)
    public var machineNodes: [NodeID] {
        graph.nodes.filter { if case .track(let t) = $0 { return voices[t].enabled }; return true }
    }

    /// Verbindungen zwischen sichtbaren Maschinen (Kabel gelöschter Generatoren bleiben unsichtbar)
    public var machineConnections: [Connection] {
        let nodes = Set(machineNodes)
        return graph.connections.filter { nodes.contains($0.from) && nodes.contains($0.to) }
    }

    /// Spuren, die als Generator in Benutzung sind (in Tracker, Maschinen und Song sichtbar)
    public var visibleTracks: [Int] { trackOrder.filter { voices[$0].enabled } }

    private func syncLane(_ lane: Int) { core?.setSongLane(lane, song) }

    /// Legt eine Region an; `pattern == nil` → das gerade bearbeitete Pattern der Spur.
    /// Auf einer Effekt-Spur ohne Pattern wird dabei ein leeres Effekt-Pattern angelegt.
    @discardableResult
    public func addRegion(track: Int, bar: Int, length: Int = 4, pattern: Int? = nil) -> UUID? {
        if let slot = effectSlot(lane: track) {
            guard graph.effect(slot) != nil else { return nil }
            checkpoint()
            if patternCount(lane: track) == 0 { _ = appendEffectPattern(slot: slot, EffectPattern(), select: true) }
        } else {
            checkpoint()
        }
        let p = pattern ?? editPattern(lane: track)
        guard p < patternCount(lane: track),
              let placed = song.place(track: track, SongRegion(bar: bar, length: length, pattern: p)) else { return nil }
        syncLane(track)
        songSelection = SongSelection(track: track, id: placed.id)
        changed()
        return placed.id
    }

    /// Verschiebt eine Region (auch auf eine andere Instrument-Spur – das Pattern wird dorthin kopiert).
    /// Effekt-Regionen bleiben auf ihrer Spur. `copy`: Original bleibt liegen (⌥-Ziehen).
    /// `makeRoom`: Regionen im Weg rücken zur Seite statt gekürzt zu werden.
    @discardableResult
    public func moveRegion(track: Int, id: UUID, toTrack: Int, bar: Int, length: Int? = nil, copy: Bool = false,
                           makeRoom: Bool = true) -> UUID? {
        guard var region = song.region(track: track, id: id) else { return nil }
        if !copy && toTrack == track && region.bar == bar && (length == nil || length == region.length) { return id }
        if toTrack != track {
            guard canShareLanes(track, toTrack), canImport(lane: track, pattern: region.pattern, into: toTrack) else { return nil }
        }
        checkpoint()
        var pattern = region.pattern
        if toTrack != track, let p = importLanePattern(from: track, region.pattern, into: toTrack, undoable: false) {
            pattern = p
        }
        if !copy { song.remove(track: track, id: id) }
        if copy { region.id = UUID() }
        region.bar = bar
        region.pattern = pattern
        if let length { region.length = max(1, length) }
        guard let placed = makeRoom ? song.placeMakingRoom(track: toTrack, region) : song.place(track: toTrack, region)
        else { return nil }
        syncLane(track)
        if toTrack != track { syncLane(toTrack) }
        songSelection = SongSelection(track: toTrack, id: placed.id)
        changed()
        return placed.id
    }

    /// Ändert die Länge (rechte Kante ziehen).
    public func resizeRegion(track: Int, id: UUID, length: Int) {
        guard let r = song.region(track: track, id: id) else { return }
        moveRegion(track: track, id: id, toTrack: track, bar: r.bar, length: length, makeRoom: false)
    }

    /// Im Arrangement markierte Spuren (⌘-/⇧-Klick auf die Köpfe): werden gemeinsam verlängert.
    public var markedLanes: Set<Int> = []

    /// Regionen, die zusammen mit einer Kante bei Takt `end` verlängert werden: je Spur die Region,
    /// die dort endet – sonst die, die über den Takt davor läuft.
    public func extendTargets(lanes: [Int], end: Int) -> [SongSelection] {
        lanes.compactMap { t in
            guard song.tracks.indices.contains(t) else { return nil }
            let r = song.tracks[t].first { $0.end == end } ?? song.region(track: t, at: end - 1)
            return r.map { SongSelection(track: t, id: $0.id) }
        }
    }

    /// Mehrere Regionen auf einmal um `delta` Takte länger/kürzer (ein Rückgängig-Schritt).
    public func resizeRegions(_ items: [SongSelection], by delta: Int) {
        let targets = items.compactMap { s in song.region(track: s.track, id: s.id).map { (s.track, $0) } }
        guard delta != 0, !targets.isEmpty else { return }
        checkpoint()
        var lanes = Set<Int>()
        for (t, r) in targets {
            var changedRegion = r
            changedRegion.length = (r.length + delta).clamped(to: 1...(maxBars - r.bar))
            song.place(track: t, changedRegion)
            lanes.insert(t)
        }
        for t in lanes { syncLane(t) }
        changed()
    }

    /// Lässt die Region ein anderes Pattern der Spur spielen.
    public func setRegionPattern(track: Int, id: UUID, pattern: Int) {
        guard var r = song.region(track: track, id: id), r.pattern != pattern, pattern < patternCount(lane: track) else { return }
        checkpoint()
        r.pattern = pattern
        song.place(track: track, r)
        syncLane(track)
        changed()
    }

    /// Setzt eine Kopie direkt hinter die Region.
    @discardableResult
    public func duplicateRegion(track: Int, id: UUID) -> UUID? {
        guard let r = song.region(track: track, id: id), r.end < maxBars else { return nil }
        return moveRegion(track: track, id: id, toTrack: track, bar: r.end, copy: true)
    }

    /// Gibt der Region eine eigene Kopie ihres Patterns (zum Variieren, ohne die anderen zu ändern).
    @discardableResult
    public func makeRegionUnique(track: Int, id: UUID) -> Int? {
        guard var r = song.region(track: track, id: id), patternCount(lane: track) < patternLimit(lane: track) else { return nil }
        checkpoint()
        let index: Int
        if let slot = effectSlot(lane: track) {
            guard let source = graph.effect(slot)?.patterns[safe: r.pattern],
                  let i = appendEffectPattern(slot: slot, source, select: false) else { return nil }
            index = i
        } else {
            index = banks[track].count
            banks[track].append(banks[track][r.pattern])
            core?.setPattern(track: track, index: index, banks[track][index])
        }
        r.pattern = index
        song.place(track: track, r)
        syncLane(track)
        changed()
        return index
    }

    public func deleteRegion(track: Int, id: UUID) {
        guard song.region(track: track, id: id) != nil else { return }
        checkpoint()
        song.remove(track: track, id: id)
        syncLane(track)
        if songSelection?.id == id { songSelection = nil }
        changed()
    }

    /// Legt ein neues, leeres Pattern an (ohne den Editor umzuschalten) und gibt die Nummer zurück.
    public func appendEmptyPattern(track: Int) -> Int? {
        guard patternCount(lane: track) < patternLimit(lane: track) else { return nil }
        checkpoint()
        if let slot = effectSlot(lane: track) {
            let length = graph.effect(slot)?.currentPattern?.length ?? 16
            return appendEffectPattern(slot: slot, EffectPattern(length: length), select: false)
        }
        let index = banks[track].count
        banks[track].append(TrackPattern(length: patterns[track].length))
        core?.setPattern(track: track, index: index, banks[track][index])
        changed()
        return index
    }

    /// Findet ein gleiches Pattern in der Bank der Zielspur oder hängt eine Kopie an.
    public func importPattern(_ pattern: TrackPattern, into track: Int, undoable: Bool = true) -> Int? {
        if let same = banks[track].firstIndex(of: pattern) { return same }
        guard banks[track].count < maxPatterns else { return nil }
        if undoable { checkpoint() }
        let index = banks[track].count
        banks[track].append(pattern)
        core?.setPattern(track: track, index: index, banks[track][index])
        changed()
        return index
    }

    /// Dürfen Patterns zwischen zwei Arrangement-Spuren wandern?
    /// Instrumente untereinander immer, Effekte nur zwischen Maschinen derselben Art (Delay → Delay 2).
    public func canShareLanes(_ a: Int, _ b: Int) -> Bool {
        if a == b { return true }
        switch (effectSlot(lane: a), effectSlot(lane: b)) {
        case (nil, nil): return true
        case let (sa?, sb?): return graph.effect(sa)?.kind != nil && graph.effect(sa)?.kind == graph.effect(sb)?.kind
        default: return false
        }
    }

    /// Ist auf der Zielspur Platz für das Pattern (oder gibt es dort schon ein gleiches)?
    private func canImport(lane: Int, pattern: Int, into target: Int) -> Bool {
        if let s = effectSlot(lane: lane), let t = effectSlot(lane: target) {
            guard let p = graph.effect(s)?.patterns[safe: pattern], let m = graph.effect(t) else { return false }
            return m.patterns.contains(p) || m.patterns.count < maxEffectPatterns
        }
        guard let p = banks[lane][safe: pattern] else { return false }
        return banks[target].contains(p) || banks[target].count < maxPatterns
    }

    /// Pattern einer Spur in eine andere übernehmen (gleiches wiederverwenden, sonst Kopie anhängen).
    public func importLanePattern(from lane: Int, _ pattern: Int, into target: Int, undoable: Bool = true) -> Int? {
        if lane == target { return pattern < patternCount(lane: lane) ? pattern : nil }
        guard canShareLanes(lane, target) else { return nil }
        if let s = effectSlot(lane: lane), let t = effectSlot(lane: target) {
            guard let p = graph.effect(s)?.patterns[safe: pattern], let m = graph.effect(t) else { return nil }
            if let same = m.patterns.firstIndex(of: p) { return same }
            guard m.patterns.count < maxEffectPatterns else { return nil }
            if undoable { checkpoint() }
            return appendEffectPattern(slot: t, p, select: false)
        }
        guard let p = banks[lane][safe: pattern] else { return nil }
        return importPattern(p, into: target, undoable: undoable)
    }

    // MARK: Effekt-Patterns

    /// Hängt ein Effekt-Pattern an (ohne Rückgängig-Punkt) und überträgt es.
    private func appendEffectPattern(slot: Int, _ pattern: EffectPattern, select: Bool) -> Int? {
        guard let i = graph.effectIndex(slot), graph.effects[i].patterns.count < maxEffectPatterns else { return nil }
        let index = graph.effects[i].patterns.count
        graph.effects[i].patterns.append(pattern)
        core?.setEffectPattern(slot: slot, index: index, pattern)
        if select || index == 0 {
            graph.effects[i].editPattern = index
            core?.setEffectEditPattern(slot: slot, index)
        }
        changed()
        return index
    }

    /// Neues leeres Effekt-Pattern (gleiche Länge wie das offene) und gleich öffnen
    @discardableResult
    public func newEffectPattern(slot: Int) -> Int? {
        guard let m = graph.effect(slot), m.patterns.count < maxEffectPatterns else { return nil }
        checkpoint()
        return appendEffectPattern(slot: slot, EffectPattern(length: m.currentPattern?.length ?? 16), select: true)
    }

    /// Kopie des offenen Effekt-Patterns anlegen und öffnen
    @discardableResult
    public func duplicateEffectPattern(slot: Int) -> Int? {
        guard let m = graph.effect(slot), let current = m.currentPattern, m.patterns.count < maxEffectPatterns else { return nil }
        checkpoint()
        return appendEffectPattern(slot: slot, current, select: true)
    }

    /// Offenes Effekt-Pattern löschen; Regionen darauf verschwinden, höhere Nummern rücken nach.
    public func deleteEffectPattern(slot: Int) {
        guard let i = graph.effectIndex(slot), graph.effects[i].currentPattern != nil else { return }
        checkpoint()
        let index = graph.effects[i].editPattern
        graph.effects[i].patterns.remove(at: index)
        graph.effects[i].editPattern = max(0, min(index, graph.effects[i].patterns.count - 1))
        song.patternRemoved(track: effectLane(slot), index: index)
        if let sel = songSelection, song.region(track: sel.track, id: sel.id) == nil { songSelection = nil }
        core?.setEffectPatterns(graph.effects[i])
        syncLane(effectLane(slot))
        changed()
    }

    public func selectEffectPattern(slot: Int, _ index: Int) {
        guard let i = graph.effectIndex(slot), graph.effects[i].patterns.indices.contains(index) else { return }
        graph.effects[i].editPattern = index
        core?.setEffectEditPattern(slot: slot, index)
        changed()
    }

    /// Einen Schritt setzen (nil = leeren). Gibt es noch kein Pattern, wird eins angelegt.
    /// `undoable: false` beim Weiterzeichnen innerhalb einer Mausbewegung.
    public func setEffectStep(slot: Int, param: Int, row: Int, _ value: Float?, undoable: Bool = true) {
        guard let i = graph.effectIndex(slot), (0..<EffectPattern.paramCount).contains(param),
              (0..<maxRows).contains(row) else { return }
        if let p = graph.effects[i].currentPattern, p[param, row] == value.map({ $0.clamped(to: 0...1) }) { return }
        if undoable { checkpoint() }
        if graph.effects[i].patterns.isEmpty {
            guard value != nil else { return }
            _ = appendEffectPattern(slot: slot, EffectPattern(), select: true)
        }
        let index = graph.effects[i].editPattern
        graph.effects[i].patterns[index][param, row] = value
        core?.setEffectPattern(slot: slot, index: index, graph.effects[i].patterns[index])
        changed()
    }

    /// Effekt-Pattern im Effekt-Tracker der Pattern-Ansicht öffnen
    public func openEffectPattern(slot: Int, _ pattern: Int? = nil) {
        guard graph.effect(slot) != nil else { return }
        if let pattern { selectEffectPattern(slot: slot, pattern) }
        setEffectCursor(slot: slot, param: effectCursor.slot == slot ? effectCursor.param : 0, row: 0)
        patternArea = .effects
        workspace = .pattern
    }

    /// Cursor im Effekt-Tracker setzen; wählt die Maschine auch für den Inspector aus
    public func setEffectCursor(slot: Int, param: Int, row: Int) {
        effectCursor = EffectCursor(slot: slot, param: param, row: row)
        if machineSelection != .node(.effect(slot)) { machineSelection = .node(.effect(slot)) }
    }

    /// Alle Regler einer Zeile leeren (⌫ im Effekt-Tracker)
    public func clearEffectRow(slot: Int, row: Int) {
        guard let i = graph.effectIndex(slot), let p = graph.effects[i].currentPattern,
              (0..<EffectPattern.paramCount).contains(where: { p[$0, row] != nil }) else { return }
        checkpoint()
        let index = graph.effects[i].editPattern
        for k in 0..<EffectPattern.paramCount { graph.effects[i].patterns[index][k, row] = nil }
        core?.setEffectPattern(slot: slot, index: index, graph.effects[i].patterns[index])
        changed()
    }

    public func clearEffectLane(slot: Int, param: Int) {
        guard let i = graph.effectIndex(slot), let p = graph.effects[i].currentPattern, !p.isEmpty(param: param) else { return }
        checkpoint()
        let index = graph.effects[i].editPattern
        graph.effects[i].patterns[index].clear(param: param)
        core?.setEffectPattern(slot: slot, index: index, graph.effects[i].patterns[index])
        changed()
    }

    public func setEffectPatternLength(slot: Int, _ length: Int) {
        guard let i = graph.effectIndex(slot), graph.effects[i].currentPattern != nil else { return }
        let len = length.clamped(to: 1...maxRows)
        let index = graph.effects[i].editPattern
        guard graph.effects[i].patterns[index].length != len else { return }
        checkpoint()
        graph.effects[i].patterns[index].length = len
        core?.setEffectPattern(slot: slot, index: index, graph.effects[i].patterns[index])
        changed()
    }

    public func setLoop(start: Int, end: Int) {
        guard start != song.loopStart || end != song.loopEnd else { return }
        checkpoint()
        song.setLoop(start: start, end: end)
        core?.setLoop(song)
        changed()
    }

    public func selectRegion(_ selection: SongSelection?) {
        songSelection = selection
        if let selection, effectSlot(lane: selection.track) == nil { setCursor(track: selection.track) }
    }

    /// Startposition im Song (Klick ins Lineal); springt beim Abspielen sofort dorthin.
    public func setSongPosition(_ bar: Int) {
        songPosition = bar.clamped(to: 0...(maxBars - 1))
        if isPlaying && playMode == .song { setPlaying(true, fromBar: songPosition) }
    }

    /// Öffnet das Pattern einer Region im Tracker.
    public func openRegion(track: Int, id: UUID) {
        if let slot = effectSlot(lane: track) {
            openEffectPattern(slot: slot, song.region(track: track, id: id)?.pattern)
            return
        }
        if let r = song.region(track: track, id: id), r.pattern < banks[track].count {
            selectPattern(track: track, r.pattern)
        }
        setCursor(track: track)
        patternArea = .tracks
        workspace = .pattern
    }

    // MARK: Klang

    public func setParam(track: Int, _ param: TrackParam, _ value: Float) {
        voices[track][param] = value
        core?.setParam(track: track, param, voices[track][param])
        changed()
    }

    public func applyPreset(_ preset: VoicePreset, track: Int) {
        checkpoint()
        let keep = voices[track]
        // Presets sind FM-Klänge; Sample und Slicer-Einstellungen bleiben für den Rückweg erhalten.
        // Ein selbst eingegebener Name bleibt, sonst heißt die Maschine wie das Preset.
        voices[track] = Voice(name: keep.customName ? keep.name : preset.name, params: preset.values,
                              muted: keep.muted, solo: keep.solo, evolve: keep.evolve,
                              generator: .fm, slicer: keep.slicer, sample: keep.sample, bass: keep.bass,
                              variation: keep.variation, poly: keep.poly, customName: keep.customName,
                              brass: keep.brass)
        core?.setVoice(track: track, voices[track])
        changed()
    }

    public func rename(track: Int, _ name: String) {
        voices[track].name = name
        // Leeres Feld = wieder automatisch benennen (nächstes Preset setzt den Namen)
        voices[track].customName = !name.trimmingCharacters(in: .whitespaces).isEmpty
        changed()
    }

    /// Ende der Eingabe: bleibt das Feld leer, bekommt die Maschine sofort einen automatischen Namen
    public func finishRename(track: Int) {
        guard voices[track].name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        voices[track].name = project.automaticName(track: track)
        voices[track].customName = false
        changed()
    }

    public func setMuted(track: Int, _ muted: Bool) {
        voices[track].muted = muted
        syncActive()
        changed()
    }

    public func setSolo(track: Int, _ solo: Bool) {
        voices[track].solo = solo
        syncActive()
        changed()
    }

    /// Ist irgendeine Spur stumm / solo? (Schalter „Alle M/S“ oben)
    public var anyMuted: Bool { voices.contains { $0.enabled && $0.muted } }
    public var anySolo: Bool { voices.contains { $0.enabled && $0.solo } }

    /// Alle Spuren stumm schalten bzw. alle wieder hörbar machen
    public func setAllMuted(_ muted: Bool) {
        for t in voices.indices where voices[t].enabled { voices[t].muted = muted }
        syncActive()
        changed()
    }

    /// Alle Spuren solo bzw. alle Solos aufheben
    public func setAllSolo(_ solo: Bool) {
        for t in voices.indices where voices[t].enabled || !solo { voices[t].solo = solo && voices[t].enabled }
        syncActive()
        changed()
    }

    public func setEvolve(track: Int, _ amount: Float) {
        voices[track].evolve = amount.clamped(to: 0...1)
        changed()
    }

    // MARK: Slicer

    public func setGenerator(track: Int, _ generator: Generator) {
        guard voices[track].generator != generator else { return }
        checkpoint()
        if generator.isMelodic && !voices[track].customName {
            voices[track].name = generator.defaultName
        }
        voices[track].generator = generator
        core?.setGenerator(track: track, generator)
        changed()
        if generator == .speech { prepareSpeech(track: track) }
    }

    // MARK: Sprache

    /// Spuren, deren Text gerade gesprochen (gerendert) wird
    public private(set) var speechRendering: Set<Int> = []
    /// Letzter Fehler beim Sprechen je Spur
    public private(set) var speechErrors: [Int: String] = [:]

    public func setSpeechParam(track: Int, _ param: SpeechParam, _ value: Float) {
        voices[track][param] = value
        core?.setSpeechParam(track: track, param, voices[track][param])
        changed()
    }

    public func applySpeechPreset(_ preset: SpeechPreset, track: Int) {
        checkpoint()
        voices[track].speech = preset.values
        voices[track].generator = .speech
        if !voices[track].customName { voices[track].name = preset.name }
        core?.setVoice(track: track, voices[track])
        changed()
        prepareSpeech(track: track)
    }

    /// Text, Stimme oder Ausdruck ändern. Gesprochen wird erst mit `speak` (die Ansicht ruft es verzögert auf).
    public func setSpeechSettings(track: Int, _ settings: SpeechSettings, undoable: Bool = false) {
        var clip = voices[track].speechClip ?? SpeechClip()
        guard clip.settings != settings else { return }
        if undoable { checkpoint() }
        clip.settings = settings
        voices[track].speechClip = clip
        changed()
    }

    /// Text in eine Aufnahme mit Wortmarken verwandeln (Systemstimme). Ersetzt die alte Aufnahme.
    public func speak(track: Int) async {
        guard let clip = voices[track].speechClip, clip.isOutdated, !speechRendering.contains(track) else { return }
        let settings = clip.settings
        speechRendering.insert(track)
        defer { speechRendering.remove(track) }
        do {
            let result = try await SpeechRenderer.shared.render(settings)
            guard var now = voices[track].speechClip else { return }
            checkpoint()
            now.audio = result.sample
            now.words = result.words
            now.spoken = settings
            voices[track].speechClip = now
            speechErrors[track] = nil
            core?.setSpeech(track: track, now)
            changed()
            // Text wurde inzwischen weiter geändert → gleich noch einmal
            if now.settings != settings { await speak(track: track) }
        } catch {
            speechErrors[track] = error.localizedDescription
        }
    }

    /// Spur ohne Text bekommt einen Starttext und wird gesprochen
    private func prepareSpeech(track: Int) {
        if voices[track].speechClip == nil {
            voices[track].speechClip = SpeechClip()
            changed()
        }
        guard voices[track].speechClip?.isOutdated == true else { return }
        Task { await speak(track: track) }
    }

    /// Ein Wort anhören
    public func auditionWord(track: Int, _ word: Int) {
        core?.auditionSlice(track: track, slice: word)
    }

    public func setSlicerParam(track: Int, _ param: SlicerParam, _ value: Float) {
        voices[track][param] = value
        core?.setSlicerParam(track: track, param, voices[track][param])
        changed()
    }

    // MARK: Poly-Synth

    public func setPolyParam(track: Int, _ param: PolyParam, _ value: Float) {
        voices[track][param] = value
        core?.setPolyParam(track: track, param, voices[track][param])
        changed()
    }

    /// Lädt einen Poly-Klang und schaltet die Spur auf den Poly-Synth.
    public func applyPolyPreset(_ preset: PolyPreset, track: Int) {
        checkpoint()
        let defaultName = !voices[track].customName
        voices[track].poly = preset.values
        voices[track].generator = .poly
        if defaultName { voices[track].name = preset.name }
        core?.setVoice(track: track, voices[track])
        changed()
    }

    // MARK: Blech

    public func setBrassParam(track: Int, _ param: BrassParam, _ value: Float) {
        voices[track][param] = value
        core?.setBrassParam(track: track, param, voices[track][param])
        changed()
    }

    /// Lädt einen Blech-Klang und schaltet die Spur auf den Blech-Generator.
    public func applyBrassPreset(_ preset: BrassPreset, track: Int) {
        checkpoint()
        voices[track].brass = preset.values
        voices[track].generator = .brass
        if !voices[track].customName { voices[track].name = preset.name }
        core?.setVoice(track: track, voices[track])
        changed()
    }

    // MARK: Wavetable, Physik, Granular, Sampler, Drone, Chip

    public func setSynthParam(track: Int, _ param: SynthParam, _ value: Float) {
        voices[track][param] = value
        core?.setSynthParam(track: track, param, voices[track][param])
        changed()
    }

    /// Sprachcomputer: neuer Text (ein Rückgängig-Schritt)
    public func setRoboText(track: Int, _ text: String) {
        guard text != voices[track].robo else { return }
        checkpoint()
        voices[track].robo = text
        core?.setRoboText(track: track, text)
        changed()
    }

    /// Lädt einen Klang und schaltet die Spur auf dessen Generator.
    public func applySynthPreset(_ preset: SynthPreset, track: Int) {
        checkpoint()
        voices[track].setSynthValues(preset.generator, preset.values)
        voices[track].generator = preset.generator
        if let text = preset.text { voices[track].robo = text }
        if !voices[track].customName { voices[track].name = preset.name }
        core?.setVoice(track: track, voices[track])
        changed()
    }

    // MARK: Bass-Synth

    public func setBassParam(track: Int, _ param: BassParam, _ value: Float) {
        voices[track][param] = value
        core?.setBassParam(track: track, param, voices[track][param])
        changed()
    }

    // MARK: Variation & Schritt-Werte

    /// 0...1: jeder Schlag weicht zufällig ab (Regler setzt selbst den Rückgängig-Punkt)
    public func setVariation(track: Int, _ amount: Float) {
        voices[track].variation = amount.clamped(to: 0...1)
        core?.setVariation(track: track, voices[track].variation)
        changed()
    }

    /// Schritt-Wert setzen (Regler setzt selbst den Rückgängig-Punkt). Sind schon alle Plätze belegt,
    /// fällt der älteste Wert heraus.
    public func setLock(track: Int, row: Int, param: Int, _ value: Float) {
        editCell(track: track, row: row, undoable: false) { c in
            c.locks.removeAll { $0.param == param }
            c.locks.append(ParamLock(param: param, value: value))
        }
    }

    public func clearLock(track: Int, row: Int, param: Int) {
        editCell(track: track, row: row) { $0.locks.removeAll { $0.param == param } }
    }

    public func clearLocks(track: Int, row: Int) {
        editCell(track: track, row: row) { $0.locks.removeAll() }
    }

    /// Lädt einen Bass-Klang und schaltet die Spur auf den Bass-Synth.
    public func applyBassPreset(_ preset: BassPreset, track: Int) {
        checkpoint()
        let defaultName = !voices[track].customName
        voices[track].bass = preset.values
        voices[track].generator = .bass
        if defaultName { voices[track].name = preset.name }
        core?.setVoice(track: track, voices[track])
        changed()
    }

    /// Lädt eine Audiodatei als Sample der Spur und schaltet sie auf Slicer.
    public func loadSample(track: Int, from url: URL) async throws {
        let sample = try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try Sample.load(from: url)
        }.value
        setSample(track: track, sample)
    }

    public func setSample(track: Int, _ sample: Sample?) {
        checkpoint()
        let wasDefaultName = !voices[track].customName
        voices[track].sample = sample
        if let sample {
            voices[track].generator = .slicer
            if wasDefaultName { voices[track].name = String(sample.name.prefix(14)) }
        }
        core?.setVoice(track: track, voices[track])
        changed()
    }

    public func auditionSlice(track: Int, slice: Int) {
        core?.auditionSlice(track: track, slice: slice)
    }

    /// Gerade klingende Scheibe (für die Anzeige), -1 = keine
    public func playingSlice(track: Int) -> Int { core?.playingSlice(track: track) ?? -1 }

    public func audition(track: Int, velocity: Int = 0xC0, pitch: Int = 0) {
        core?.trigger(track: track, velocity: Float(velocity) / 255, pitch: Float(pitch))
    }

    private func syncActive() {
        let p = project
        for t in 0..<maxTracks { core?.setActive(track: t, active: p.isAudible(t)) }
    }

    // MARK: Maschinen & Verbindungen

    public func displayName(_ node: NodeID) -> String {
        switch node {
        case .track(let t): voices[t].name
        case .master: "Master"
        case .effect(let s): graph.effect(s)?.name ?? "?"
        case .lfo(let i): graph.lfo(i)?.name ?? "LFO"
        }
    }

    @discardableResult
    public func addEffect(_ kind: MachineKind, at position: Point) -> NodeID? {
        guard let slot = graph.freeSlot else { return nil }
        checkpoint()
        let sameKind = graph.effects.filter { $0.kind == kind }.count
        let machine = EffectMachine(id: slot, kind: kind,
                                    name: sameKind == 0 ? kind.name : "\(kind.name) \(sameKind + 1)",
                                    position: position)
        graph.effects.append(machine)
        song.removeAll(track: effectLane(slot))
        syncLane(effectLane(slot))
        core?.setEffectMachine(machine)
        machineSelection = .node(.effect(slot))
        changed()
        return .effect(slot)
    }

    public func removeEffect(slot: Int, undoable: Bool = true) {
        guard let index = graph.effectIndex(slot) else { return }
        if undoable { checkpoint() }
        let node = NodeID.effect(slot)
        // Was in den Effekt lief, läuft danach direkt dorthin, wohin der Effekt ging (Spur → Effekt → Master
        // wird Spur → Master). Pegel der eingehenden Verbindung bleibt.
        let inputs = graph.connections.filter { $0.to == node }
        let outputs = graph.connections.filter { $0.from == node }
        graph.connections.removeAll { $0.from == node || $0.to == node }
        graph.effects.remove(at: index)
        for i in inputs {
            for o in outputs where graph.canConnect(i.from, o.to) {
                graph.connections.append(Connection(i.from, o.to, gain: i.gain))
            }
        }
        purgeLFOTargets(node)
        song.removeAll(track: effectLane(slot))
        if songSelection?.track == effectLane(slot) { songSelection = nil }
        syncLane(effectLane(slot))
        core?.setRouting(graph)
        core?.setEffect(slot: slot, kind: nil)
        if machineSelection?.involves(node) == true { machineSelection = nil }
        changed()
    }

    /// Effekt stumm schalten (Ausgang still) – wie M bei Spuren
    public func setEffectMuted(slot: Int, _ on: Bool) {
        guard let i = graph.effectIndex(slot), graph.effects[i].muted != on else { return }
        graph.effects[i].muted = on
        core?.setEffectState(slot: slot, muted: on, bypassed: graph.effects[i].bypassed)
        changed()
    }

    /// Effekt umgehen (Bypass): das Signal läuft unbearbeitet durch
    public func setEffectBypassed(slot: Int, _ on: Bool) {
        guard let i = graph.effectIndex(slot), graph.effects[i].bypassed != on else { return }
        graph.effects[i].bypassed = on
        core?.setEffectState(slot: slot, muted: graph.effects[i].muted, bypassed: on)
        changed()
    }

    // MARK: Generatoren hinzufügen / löschen

    /// Freie Spur für einen neuen Generator (nil = alle belegt)
    public var freeTrack: Int? { (0..<maxTracks).first { !voices[$0].enabled } }

    /// Neuer Generator (Klangquelle) auf der nächsten freien Spur: leeres Pattern, Region im Song, Kabel zum Master.
    @discardableResult
    public func addGenerator(_ generator: Generator, at position: Point) -> Int? {
        guard let t = freeTrack else { return nil }
        checkpoint()
        var voice = Voice(name: "", generator: generator)
        if generator == .fm { voice = Voice(preset: VoicePreset.named("Blip")) }
        if generator == .brass { voice.brass = BrassPreset.all[0].values }  // Trompete
        voice.enabled = true
        voice.customName = false
        voices[t] = voice
        voices[t].name = project.automaticName(track: t, base: generator.defaultName)
        // neue Spur: ans Ende, ohne Gruppe
        for i in trackGroups.indices { trackGroups[i].tracks.removeAll { $0 == t } }
        trackGroups = TrackOrdering.cleaned(trackGroups)
        trackOrder = TrackOrdering.grouped(trackOrder.filter { $0 != t } + [t], trackGroups)
        banks[t] = [TrackPattern(length: 16)]
        editPatterns[t] = 0
        song.removeAll(track: t)
        song.place(track: t, SongRegion(bar: song.loopStart, length: song.loopEnd - song.loopStart, pattern: 0))
        graph.connections.removeAll { $0.from == .track(t) }
        graph.setPosition(position, of: .track(t))
        graph.connections.append(Connection(.track(t), .master))
        core?.load(project)
        if generator == .speech { prepareSpeech(track: t) }
        cursorTrack = t
        cursorRow = 0
        machineSelection = .node(.track(t))
        changed()
        return t
    }

    /// Ganzes Drum-Kit anlegen: je Teil eine FM-Spur mit Startgroove, zusammen in einer Gruppe (ein Rückgängig-Schritt).
    @discardableResult
    public func addKit(_ kit: DrumKit, at origin: Point, undoable: Bool = true) -> [Int] {
        let free = (0..<maxTracks).filter { !voices[$0].enabled }
        guard !free.isEmpty else { return [] }
        if undoable { checkpoint() }
        var made: [Int] = []
        for (i, part) in kit.parts.enumerated() where i < free.count {
            let t = free[i]
            var voice: Voice
            if part.generator == .poly, let poly = PolyPreset.everything.first(where: { $0.name == part.preset }) {
                voice = Voice(name: poly.name, generator: .poly, poly: poly.values)
            } else {
                voice = Voice(preset: VoicePreset.named(part.preset))
            }
            voice.enabled = true
            voice.customName = false
            voices[t] = voice
            voices[t].name = project.automaticName(track: t, base: part.preset)
            for g in trackGroups.indices { trackGroups[g].tracks.removeAll { $0 == t } }
            banks[t] = [part.pattern]
            editPatterns[t] = 0
            song.removeAll(track: t)
            song.place(track: t, SongRegion(bar: song.loopStart, length: song.loopEnd - song.loopStart, pattern: 0))
            graph.connections.removeAll { $0.from == .track(t) }
            let start = MachineLayout().snap(origin)
            graph.setPosition(Point(max(72, start.x), max(48, start.y) + Double(i) * 72), of: .track(t))
            graph.connections.append(Connection(.track(t), .master))
            made.append(t)
        }
        let used = Set(trackGroups.map(\.color))
        let color = (0..<TrackGroup.palette.count).first { !used.contains($0) } ?? trackGroups.count % TrackGroup.palette.count
        trackGroups = TrackOrdering.cleaned(trackGroups + [TrackGroup(name: kit.name, color: color, tracks: made)])
        trackOrder = TrackOrdering.grouped(trackOrder.filter { !made.contains($0) } + made, trackGroups)
        core?.load(project)
        cursorTrack = made[0]
        cursorRow = 0
        machineSelection = .node(.track(made[0]))
        changed()
        return made
    }

    /// Gruppe samt ihren Spuren (Generatoren) löschen – ein Rückgängig-Schritt
    public func deleteGroup(_ id: UUID) {
        guard let g = group(id: id) else { return }
        let nodes = Set(g.tracks.filter { voices[$0].enabled }.map(NodeID.track))
        if nodes.isEmpty {
            ungroup(id)
            return
        }
        deleteMachines(nodes)
        trackGroups = TrackOrdering.cleaned(trackGroups.filter { $0.id != id })
        changed()
    }

    /// Spuren einer Gruppe durch ein Kit ersetzen: gleiche Stelle in Maschinen-Ansicht und Spur-Reihenfolge, gleiche Farbe.
    @discardableResult
    public func replaceGroup(_ id: UUID, with kit: DrumKit) -> [Int] {
        guard let g = group(id: id) else { return [] }
        let members = g.tracks.filter { voices[$0].enabled }
        let positions = members.map { graph.position(of: .track($0)) }
        let origin = Point(positions.map(\.x).min() ?? 300, positions.map(\.y).min() ?? 200)
        let orderIndex = members.compactMap { trackOrder.firstIndex(of: $0) }.min() ?? trackOrder.count
        checkpoint()
        for t in members { removeGenerator(track: t, undoable: false) }
        trackGroups = TrackOrdering.cleaned(trackGroups.filter { $0.id != id })
        let made = addKit(kit, at: origin, undoable: false)
        guard !made.isEmpty else { changed(); return [] }
        if let i = trackGroups.firstIndex(where: { $0.tracks == made }) {
            trackGroups[i].color = g.color
        }
        var order = trackOrder.filter { !made.contains($0) }
        order.insert(contentsOf: made, at: min(orderIndex, order.count))
        trackOrder = TrackOrdering.grouped(order, trackGroups)
        changed()
        return made
    }

    /// Generator löschen: Spur wird frei, Kabel und Song-Regionen verschwinden (Rückgängig bringt alles zurück).
    public func removeGenerator(track t: Int, undoable: Bool = true) {
        guard voices[t].enabled else { return }
        if undoable { checkpoint() }
        voices[t].enabled = false
        voices[t].muted = false
        voices[t].solo = false
        graph.connections.removeAll { $0.from == .track(t) }
        purgeLFOTargets(.track(t))
        song.removeAll(track: t)
        if songSelection?.track == t { songSelection = nil }
        if machineSelection?.involves(.track(t)) == true { machineSelection = nil }
        core?.setRouting(graph)
        syncLane(t)
        syncActive()
        clampCursor()
        changed()
    }

    // MARK: Spur-Reihenfolge und Gruppen

    /// Eine Zeile im Arrangement: eine Spur (bzw. Effekt-Spur) oder der Kopf einer Gruppe
    public enum SongRow: Hashable, Sendable {
        case lane(Int)
        case group(UUID)

        public var lane: Int? { if case .lane(let l) = self { return l }; return nil }
    }

    public func group(of track: Int) -> TrackGroup? { trackGroups.first { $0.tracks.contains(track) } }
    public func group(id: UUID) -> TrackGroup? { trackGroups.first { $0.id == id } }

    /// Sichtbare Mitglieder einer Gruppe in Anzeige-Reihenfolge
    public func members(of id: UUID) -> [Int] {
        guard let g = group(id: id) else { return [] }
        return visibleTracks.filter { g.tracks.contains($0) }
    }

    /// Spalten im Tracker: sichtbare Spuren ohne die Mitglieder zugeklappter Gruppen
    public var trackerColumns: [Int] {
        let hidden = Set(trackGroups.filter(\.collapsed).flatMap(\.tracks))
        let cols = visibleTracks.filter { !hidden.contains($0) }
        return cols.isEmpty ? Array(visibleTracks.prefix(1)) : cols
    }

    /// Plätze im Tracker: Spuren, zugeklappte Gruppen als eine Spalte an der Stelle ihres ersten Mitglieds
    public var trackerSlots: [SongRow] {
        var out: [SongRow] = []
        var seen = Set<UUID>()
        for t in visibleTracks {
            if let g = group(of: t), g.collapsed {
                if seen.insert(g.id).inserted { out.append(.group(g.id)) }
            } else {
                out.append(.lane(t))
            }
        }
        return out
    }

    /// Gruppen mit mindestens einer sichtbaren Spur, in Anzeige-Reihenfolge
    public var visibleGroups: [TrackGroup] {
        var seen = Set<UUID>()
        return visibleTracks.compactMap { group(of: $0) }.filter { seen.insert($0.id).inserted }
    }

    /// Zeilen im Arrangement: Gruppenköpfe, darunter (falls aufgeklappt) ihre Spuren, dann die Effekt-Spuren
    public var songRows: [SongRow] {
        var rows: [SongRow] = []
        var seen = Set<UUID>()
        for t in visibleTracks {
            if let g = group(of: t) {
                if seen.insert(g.id).inserted { rows.append(.group(g.id)) }
                if !g.collapsed { rows.append(.lane(t)) }
            } else {
                rows.append(.lane(t))
            }
        }
        return rows + graph.effects.map(\.id).sorted().map { .lane(effectLane($0)) }
    }

    private func applyOrder(_ order: [Int]) {
        trackGroups = TrackOrdering.cleaned(trackGroups)
        trackOrder = TrackOrdering.grouped(order, trackGroups)
    }

    /// Spur verschieben: vor `before` (nil = ans Ende) und in die Gruppe `group` (nil = keine Gruppe)
    public func moveTrack(_ t: Int, before: Int?, group: UUID?) {
        guard before != t || self.group(of: t)?.id != group else { return }
        let old = (trackOrder, trackGroups)
        var order = trackOrder.filter { $0 != t }
        var groups = trackGroups
        for i in groups.indices { groups[i].tracks.removeAll { $0 == t } }
        if let group, let i = groups.firstIndex(where: { $0.id == group }) { groups[i].tracks.append(t) }
        if let before, let i = order.firstIndex(of: before) { order.insert(t, at: i) } else { order.append(t) }
        trackGroups = groups
        applyOrder(order)
        guard (trackOrder, trackGroups) != old else { return }
        let new = (trackOrder, trackGroups)
        (trackOrder, trackGroups) = old
        checkpoint()
        (trackOrder, trackGroups) = new
        changed()
    }

    // MARK: Live-Umstellen (Ziehen mit Platz machen)

    /// Gruppe einer Zeile (Gruppenkopf oder Mitglied)
    private func rowGroup(_ r: SongRow?) -> UUID? {
        switch r {
        case .group(let id)?: id
        case .lane(let l)?: group(of: l)?.id
        case nil: nil
        }
    }

    /// Neue Reihenfolge, wenn `item` (Spur oder Gruppe) so gezogen wird, dass seine Mitte bei `center` liegt
    /// (in Zeilen gemessen, 0 = Oberkante der ersten Zeile). `rows`: angezeigte Spuren/Gruppenköpfe ohne Effekte.
    /// Gruppen bewegen sich als Block und springen über andere Gruppen hinweg; Spuren können in Gruppen hinein.
    public func reorderedRows(dragging item: SongRow, in rows: [SongRow], center: Double) -> [SongRow] {
        var byGroup: UUID?
        if case .group(let id) = item { byGroup = id }
        var units: [[SongRow]] = []
        for r in rows {
            if byGroup != nil, let key = rowGroup(r), let last = units.last, rowGroup(last[0]) == key {
                units[units.count - 1].append(r)
            } else {
                units.append([r])
            }
        }
        guard let di = units.firstIndex(where: { $0.contains(item) || (byGroup != nil && rowGroup($0[0]) == byGroup) })
        else { return rows }
        // Maßgeblich ist die Kante des gezogenen Blocks, nicht seine Mitte: nach oben gezogen tauscht ein
        // Nachbar, sobald die Oberkante seine Mitte überquert, nach unten die Unterkante. So reagiert auch
        // eine große Gruppe sofort (mit der Mitte müsste man sie um ihre halbe Höhe weiter schieben).
        let size = Double(units[di].count)
        let top = center - size / 2, bottom = center + size / 2
        var pos = 0.0, j = 0
        for (k, u) in units.enumerated() {
            let mid = pos + Double(u.count) / 2
            if k < di ? !(top < mid) : (k > di && bottom > mid) { j += 1 }
            pos += Double(u.count)
        }
        let dragged = units.remove(at: di)
        units.insert(dragged, at: j)
        return units.flatMap { $0 }
    }

    /// In welcher Gruppe landet Spur `t` an ihrem Platz in `rows`? Direkt unter einem Gruppenkopf oder zwischen
    /// zwei Mitgliedern = in der Gruppe; am Rand ihrer bisherigen Gruppe bleibt sie drin; sonst keine Gruppe.
    public func reorderGroup(track t: Int, in rows: [SongRow]) -> UUID? {
        guard let k = rows.firstIndex(of: .lane(t)) else { return group(of: t)?.id }
        let above = k > 0 ? rows[k - 1] : nil
        let below = k + 1 < rows.count ? rows[k + 1] : nil
        // unter einem aufgeklappten Gruppenkopf = hinein; neben einer zugeklappten Gruppe bleibt sie draußen
        if case .group(let id)? = above { return group(id: id)?.collapsed == true ? nil : id }
        let belowIsHeader: Bool = { if case .group? = below { return true }; return false }()
        let ga = rowGroup(above), gb = belowIsHeader ? nil : rowGroup(below)
        if let ga, ga == gb { return ga }
        if let current = group(of: t)?.id, ga == current || gb == current { return current }
        return nil
    }

    /// Vorschau: Spur `t` ans Ende der Gruppe `id` (hinter ihr letztes Mitglied bzw. ihre zugeklappte Spalte)
    public func reorderedRows(joining t: Int, group id: UUID, in rows: [SongRow]) -> [SongRow] {
        var out = rows.filter { $0 != .lane(t) }
        let members = Set(members(of: id))
        guard let last = out.lastIndex(where: { $0 == .group(id) || ($0.lane.map(members.contains) ?? false) })
        else { return rows }
        out.insert(.lane(t), at: last + 1)
        return out
    }

    /// Spur `t` in die Gruppe `id` aufnehmen – sie steht danach hinter dem letzten Mitglied (ein Rückgängig-Schritt)
    public func joinGroup(track t: Int, group id: UUID) {
        guard let g = group(id: id), !g.tracks.contains(t) else { return }
        let order = trackOrder.filter { $0 != t }
        guard let last = order.lastIndex(where: g.tracks.contains) else { return }
        moveTrack(t, before: order[(last + 1)...].first, group: id)
    }

    /// Erste Spur einer Zeile: die Spur selbst bzw. das erste Mitglied einer (zugeklappten) Gruppe.
    /// Ein Gruppenkopf über aufgeklappten Mitgliedern liefert nil – dort zählt das folgende Mitglied.
    private func firstTrack(of row: SongRow) -> Int? {
        switch row {
        case .lane(let l): return l
        case .group(let id):
            guard let g = group(id: id), g.collapsed else { return nil }
            return trackOrder.first(where: g.tracks.contains)
        }
    }

    /// Übernimmt eine Live-Umstellung (ein Rückgängig-Schritt)
    public func commitReorder(dragging item: SongRow, rows: [SongRow]) {
        switch item {
        case .lane(let t):
            guard let k = rows.firstIndex(of: item) else { return }
            // nächste Zeile mit Spur – eine zugeklappte Gruppe zählt mit ihrer ersten Spur
            let before = rows[(k + 1)...].lazy.compactMap { self.firstTrack(of: $0) }.first { $0 != t }
            moveTrack(t, before: before, group: reorderGroup(track: t, in: rows))
        case .group(let id):
            let members = Set(members(of: id))
            guard let last = rows.lastIndex(where: { $0 == item || ($0.lane.map(members.contains) ?? false) }) else { return }
            let before = rows[(last + 1)...].lazy.compactMap { self.firstTrack(of: $0) }.first { !members.contains($0) }
            moveGroup(id, before: before)
        }
    }

    /// Ganze Gruppe verschieben: vor die Spur `before` (bzw. vor deren Gruppe); nil = ans Ende
    public func moveGroup(_ id: UUID, before: Int?) {
        guard let g = group(id: id) else { return }
        if let before, g.tracks.contains(before) { return }
        let members = trackOrder.filter { g.tracks.contains($0) }
        var order = trackOrder.filter { !g.tracks.contains($0) }
        var anchor = before
        if let b = before, let other = self.group(of: b) { anchor = trackOrder.first { other.tracks.contains($0) } }
        if let anchor, let i = order.firstIndex(of: anchor) { order.insert(contentsOf: members, at: i) } else { order += members }
        guard order != trackOrder else { return }
        checkpoint()
        applyOrder(order)
        changed()
    }

    /// Neue Gruppe aus Spuren; sie steht dort, wo die erste davon stand
    @discardableResult
    public func createGroup(tracks: [Int], name: String? = nil) -> UUID? {
        let list = tracks.filter { (0..<maxTracks).contains($0) }
        guard !list.isEmpty else { return nil }
        checkpoint()
        for i in trackGroups.indices { trackGroups[i].tracks.removeAll { list.contains($0) } }
        let used = Set(trackGroups.map(\.color))
        let color = (0..<TrackGroup.palette.count).first { !used.contains($0) } ?? trackGroups.count % TrackGroup.palette.count
        let g = TrackGroup(name: name ?? "Gruppe \(trackGroups.count + 1)", color: color, tracks: list)
        trackGroups.append(g)
        // zusammenrücken an der ersten Spur
        let first = trackOrder.first { list.contains($0) }!
        var order = trackOrder.filter { !list.contains($0) || $0 == first }
        let rest = trackOrder.filter { list.contains($0) && $0 != first }
        order.insert(contentsOf: rest, at: order.firstIndex(of: first)! + 1)
        applyOrder(order)
        changed()
        return g.id
    }

    /// Spur aus ihrer Gruppe nehmen; sie steht danach direkt hinter der Gruppe
    public func removeFromGroup(track t: Int) {
        guard let g = group(of: t) else { return }
        let after = trackOrder.last { g.tracks.contains($0) && $0 != t }
        let next = after.flatMap { a in trackOrder.drop(while: { $0 != a }).dropFirst().first { !g.tracks.contains($0) } }
        moveTrack(t, before: next, group: nil)
    }

    /// Gruppe auflösen – die Spuren bleiben, wo sie sind
    public func ungroup(_ id: UUID) {
        guard group(id: id) != nil else { return }
        checkpoint()
        trackGroups.removeAll { $0.id == id }
        applyOrder(trackOrder)
        changed()
    }

    public func renameGroup(_ id: UUID, _ name: String) {
        guard let i = trackGroups.firstIndex(where: { $0.id == id }) else { return }
        trackGroups[i].name = name
        changed()
    }

    public func setGroupColor(_ id: UUID, _ color: Int) {
        guard let i = trackGroups.firstIndex(where: { $0.id == id }), trackGroups[i].color != color else { return }
        checkpoint()
        trackGroups[i].color = color.clamped(to: 0...(TrackGroup.palette.count - 1))
        changed()
    }

    /// Zuklappen ist Ansichtssache: kein eigener Rückgängig-Schritt
    public func setGroupCollapsed(_ id: UUID, _ collapsed: Bool) {
        guard let i = trackGroups.firstIndex(where: { $0.id == id }) else { return }
        trackGroups[i].collapsed = collapsed
        if collapsed, trackGroups[i].tracks.contains(cursorTrack),
           let t = trackerColumns.first(where: { !trackGroups[i].tracks.contains($0) }) {
            cursorTrack = t
            clampCursor()
        }
        changed()
    }

    /// Alle Spuren der Gruppe stumm bzw. solo
    public func setGroupMuted(_ id: UUID, _ muted: Bool) {
        for t in members(of: id) { voices[t].muted = muted }
        syncActive()
        changed()
    }

    public func setGroupSolo(_ id: UUID, _ solo: Bool) {
        for t in members(of: id) { voices[t].solo = solo }
        syncActive()
        changed()
    }

    public func isGroupMuted(_ id: UUID) -> Bool {
        let m = members(of: id)
        return !m.isEmpty && m.allSatisfy { voices[$0].muted }
    }

    public func isGroupSolo(_ id: UUID) -> Bool {
        let m = members(of: id)
        return !m.isEmpty && m.allSatisfy { voices[$0].solo }
    }

    // MARK: LFO (Modulatoren)

    /// Ein Regler, den ein LFO bewegen kann
    public struct ModParam: Hashable, Sendable, Identifiable {
        public var space: ModSpace
        public var param: Int
        public var label: String
        public var id: String { "\(space.rawValue).\(param)" }
    }

    @discardableResult
    public func addLFO(at position: Point) -> NodeID? {
        guard let slot = graph.freeLFOSlot else { return nil }
        checkpoint()
        let n = graph.lfos.count
        let lfo = LFO(id: slot, name: n == 0 ? "LFO" : "LFO \(n + 1)", position: position)
        graph.lfos.append(lfo)
        syncLFO(slot)
        machineSelection = .node(.lfo(slot))
        changed()
        return .lfo(slot)
    }

    public func removeLFO(slot: Int, undoable: Bool = true) {
        guard let i = graph.lfoIndex(slot) else { return }
        if undoable { checkpoint() }
        graph.lfos.remove(at: i)
        core?.setLFO(slot: slot, nil, in: graph)
        if machineSelection?.involves(.lfo(slot)) == true { machineSelection = nil }
        changed()
    }

    public func renameLFO(slot: Int, _ name: String) {
        updateLFO(slot, undoable: false) { $0.name = name }
    }

    public func setLFOShape(slot: Int, _ shape: LFOShape) { updateLFO(slot) { $0.shape = shape } }
    public func setLFOMuted(slot: Int, _ on: Bool) { updateLFO(slot) { $0.muted = on } }
    /// Im Takt ↔ frei: die Rate wird so umgerechnet, dass das Tempo ungefähr gleich bleibt
    public func setLFOSync(slot: Int, _ on: Bool) {
        guard let lfo = graph.lfo(slot), lfo.sync != on else { return }
        let bpm = Double(self.bpm)
        updateLFO(slot) { l in
            if on {
                let rows = (1 / Double(max(l.hertz, 0.001))) / (60 / bpm / 4)  // Periode in Sechzehnteln
                l.rate = LFO.syncRate(rows: Int(rows.rounded()))
            } else {
                let hz = 1 / (Double(l.periodRows) * 60 / bpm / 4)
                l.rate = Float(log(max(0.02, hz) / 0.02) / log(1500)).clamped(to: 0...1)
            }
            l.sync = on
        }
    }
    /// Regler: setzt selbst den Rückgängig-Punkt
    public func setLFORate(slot: Int, _ rate: Float) { updateLFO(slot, undoable: false) { $0.rate = rate.clamped(to: 0...1) } }
    public func setLFOPhase(slot: Int, _ phase: Float) { updateLFO(slot, undoable: false) { $0.phase = phase.clamped(to: 0...1) } }

    /// Neues Ziel. Gibt false zurück, wenn es schon da ist oder alle Plätze belegt sind.
    @discardableResult
    public func addLFOTarget(slot: Int, _ target: LFOTarget) -> Bool {
        guard let lfo = graph.lfo(slot), lfo.targets.count < maxLFOTargets, graph.exists(target.node),
              !lfo.targets.contains(where: { $0.node == target.node && $0.space == target.space && $0.param == target.param })
        else { return false }
        updateLFO(slot) { $0.targets.append(target) }
        return true
    }

    /// LFO auf eine Maschine legen: nimmt den naheliegendsten Regler (Filter-Cutoff, Tonhöhe …)
    @discardableResult
    public func modulate(slot: Int, node: NodeID) -> Bool {
        let params = modParams(for: node)
        let used = Set(graph.lfo(slot)?.targets.filter { $0.node == node }.map { "\($0.space.rawValue).\($0.param)" } ?? [])
        let preferred = preferredModParam(for: node, params)
        guard let pick = ([preferred].compactMap { $0 } + params).first(where: { !used.contains($0.id) }) else { return false }
        return addLFOTarget(slot: slot, LFOTarget(node: node, space: pick.space, param: pick.param, depth: 0.5))
    }

    public func setLFOTargetDepth(slot: Int, index: Int, _ depth: Float) {
        updateLFO(slot, undoable: false) { l in
            if l.targets.indices.contains(index) { l.targets[index].depth = depth.clamped(to: -1...1) }
        }
    }

    public func setLFOTargetParam(slot: Int, index: Int, _ param: ModParam) {
        updateLFO(slot) { l in
            guard l.targets.indices.contains(index) else { return }
            l.targets[index].space = param.space
            l.targets[index].param = param.param
        }
    }

    public func removeLFOTarget(slot: Int, index: Int) {
        updateLFO(slot) { l in if l.targets.indices.contains(index) { l.targets.remove(at: index) } }
    }

    /// Regler, die ein LFO an dieser Maschine bewegen kann
    public func modParams(for node: NodeID) -> [ModParam] {
        switch node {
        case .effect(let s):
            guard let m = graph.effect(s) else { return [] }
            return m.kind.params.map { ModParam(space: .effect, param: $0, label: m.kind.label($0)) }
        case .track(let t):
            let mix = ModSpace.mixParams.map { ModParam(space: .voice, param: $0.rawValue, label: $0.label) }
            switch voices[t].generator {
            case .fm: return TrackParam.allCases.map { ModParam(space: .voice, param: $0.rawValue, label: $0.label) }
            case .slicer: return SlicerParam.allCases.map { ModParam(space: .slicer, param: $0.rawValue, label: $0.label) } + mix
            case .bass: return BassParam.allCases.map { ModParam(space: .bass, param: $0.rawValue, label: $0.label) } + mix
            case .poly: return PolyParam.allCases.map { ModParam(space: .poly, param: $0.rawValue, label: $0.label) } + mix
            case .speech: return SpeechParam.allCases.map { ModParam(space: .speech, param: $0.rawValue, label: $0.label) } + mix
            case .brass: return BrassParam.allCases.map { ModParam(space: .brass, param: $0.rawValue, label: $0.label) } + mix
            case let g:
                guard let space = g.synthSpace else { return mix }
                return g.synthParams.map { ModParam(space: space, param: $0.index, label: $0.label) } + mix
            }
        default: return []
        }
    }

    private func preferredModParam(for node: NodeID, _ params: [ModParam]) -> ModParam? {
        switch node {
        case .track(let t):
            switch voices[t].generator {
            case .fm: return params.first { $0.space == .voice && $0.param == TrackParam.tune.rawValue }
            case .slicer: return params.first { $0.space == .slicer && $0.param == SlicerParam.tune.rawValue }
            case .bass: return params.first { $0.space == .bass && $0.param == BassParam.cutoff.rawValue }
            case .poly: return params.first { $0.space == .poly && $0.param == PolyParam.cutoff.rawValue }
            case .speech: return params.first { $0.space == .speech && $0.param == SpeechParam.tune.rawValue }
            case .brass: return params.first { $0.space == .brass && $0.param == BrassParam.bright.rawValue }
            case let g:
                let key = [Generator.wave: "position", .phys: "tone", .grain: "position", .sampler: "cutoff",
                           .drone: "cutoff", .chip: "pwm", .strings: "position", .robo: "formant"][g]
                guard let p = key.flatMap(g.synthParam) else { return params.first }
                return params.first { $0.space == g.synthSpace && $0.param == p.index }
            }
        case .effect(let s):
            guard let m = graph.effect(s) else { return nil }
            return params.first { !m.kind.isMomentary($0.param) }
        default: return nil
        }
    }

    /// Name des Reglers ohne Maschine, z. B. „Cutoff“
    public func modParamLabel(_ t: LFOTarget) -> String {
        switch t.space {
        case .effect:
            if case .effect(let s) = t.node, let m = graph.effect(s), t.param < m.kind.paramCount { return m.kind.label(t.param) }
            return "?"
        case .voice: return TrackParam(rawValue: t.param)?.label ?? "?"
        case .slicer: return SlicerParam(rawValue: t.param)?.label ?? "?"
        case .bass: return BassParam(rawValue: t.param)?.label ?? "?"
        case .poly: return PolyParam(rawValue: t.param)?.label ?? "?"
        case .speech: return SpeechParam(rawValue: t.param)?.label ?? "?"
        case .brass: return BrassParam(rawValue: t.param)?.label ?? "?"
        case let space:
            guard let g = space.synthGenerator, t.param < g.synthParams.count else { return "?" }
            return g.synthParams[t.param].label
        }
    }

    /// Wirkt das Ziel gerade? (Nein, wenn die Spur inzwischen einen anderen Generator hat.)
    public func isLFOTargetActive(_ t: LFOTarget) -> Bool {
        guard graph.exists(t.node) else { return false }
        guard case .track(let i) = t.node else { return t.space == .effect }
        guard voices[i].enabled else { return false }
        switch t.space {
        case .voice:
            return voices[i].generator == .fm || ModSpace.mixParams.contains { $0.rawValue == t.param }
        case .slicer: return voices[i].generator == .slicer
        case .bass: return voices[i].generator == .bass
        case .poly: return voices[i].generator == .poly
        case .speech: return voices[i].generator == .speech
        case .brass: return voices[i].generator == .brass
        case .effect: return false
        case let space: return voices[i].generator == space.synthGenerator
        }
    }

    /// Welche LFOs diesen Regler bewegen (für die Anzeige in den Reglern)
    public func lfoNames(moving node: NodeID, space: ModSpace, param: Int) -> [String] {
        graph.lfos.filter { l in !l.muted && l.targets.contains { $0.node == node && $0.space == space && $0.param == param } }
            .map(\.name)
    }

    private func updateLFO(_ slot: Int, undoable: Bool = true, _ body: (inout LFO) -> Void) {
        guard let i = graph.lfoIndex(slot) else { return }
        var lfo = graph.lfos[i]
        body(&lfo)
        guard lfo != graph.lfos[i] else { return }
        if undoable { checkpoint() }
        graph.lfos[i] = lfo
        syncLFO(slot)
        changed()
    }

    private func syncLFO(_ slot: Int) { core?.setLFO(slot: slot, graph.lfo(slot), in: graph) }

    /// Ziele einer gelöschten Maschine entfernen
    private func purgeLFOTargets(_ node: NodeID) {
        for i in graph.lfos.indices where graph.lfos[i].targets.contains(where: { $0.node == node }) {
            graph.lfos[i].targets.removeAll { $0.node == node }
            syncLFO(graph.lfos[i].id)
        }
    }

    public func renameEffect(slot: Int, _ name: String) {
        guard let i = graph.effectIndex(slot) else { return }
        graph.effects[i].name = name
        changed()
    }

    public func effectParam(slot: Int, _ param: Int) -> Float {
        graph.effect(slot).map { param < $0.params.count ? $0.params[param] : 0 } ?? 0
    }

    public func setEffectParam(slot: Int, _ param: Int, _ value: Float) {
        guard let i = graph.effectIndex(slot), param < graph.effects[i].params.count else { return }
        let v = value.clamped(to: 0...1)
        core?.setEffectParam(slot: slot, param, v)
        guard !graph.effects[i].kind.isMomentary(param) else { return }  // Moment-Taster wird nicht gespeichert
        graph.effects[i].params[param] = v
        changed()
    }

    /// Zu Beginn einer Ziehbewegung aufrufen, damit Verschieben rückgängig gemacht werden kann.
    public func beginMove() { checkpoint() }

    public func moveNode(_ node: NodeID, to position: Point) {
        graph.setPosition(position, of: node)
        changed()
    }

    /// Nach dem Verschieben: Kasten aufs Raster einrasten
    public func snapNode(_ node: NodeID) {
        let p = MachineLayout().snap(graph.position(of: node))
        guard p != graph.position(of: node) else { return }
        graph.setPosition(Point(max(72, p.x), max(48, p.y)), of: node)
        changed()
    }

    /// Mehrere Maschinen gemeinsam einrasten: alle rücken um denselben Versatz – so bleibt ihr Abstand
    /// zueinander erhalten (einzeln gerundet würden sie gegeneinander verrutschen).
    public func snapNodes(_ nodes: [NodeID], anchor: NodeID) {
        let layout = MachineLayout()
        let a = graph.position(of: anchor)
        let target = layout.snap(a)
        var dx = target.x - a.x, dy = target.y - a.y
        let positions = nodes.map { graph.position(of: $0) }
        // nicht über den linken/oberen Rand
        while let minX = positions.map(\.x).min(), minX + dx < 72 - 0.5 { dx += layout.grid }
        while let minY = positions.map(\.y).min(), minY + dy < 48 - 0.5 { dy += layout.grid }
        guard dx != 0 || dy != 0 else { return }
        for (n, p) in zip(nodes, positions) { graph.setPosition(Point(p.x + dx, p.y + dy), of: n) }
        changed()
    }

    /// Aufräumen: Signalfluss in Spalten von links nach rechts, alles auf dem Raster (rückgängig machbar)
    public func tidyMachines() {
        // Generatoren in Spur-Reihenfolge, Gruppen beisammen – so umschließt jeder Gruppenrahmen nur seine Mitglieder
        let rank = Dictionary(uniqueKeysWithValues: visibleTracks.enumerated().map { (NodeID.track($1), $0) })
        var block: [NodeID: UUID] = [:]
        for g in trackGroups { for t in g.tracks { block[.track(t)] = g.id } }
        let positions = MachineLayout().arrange(graph, nodes: machineNodes, order: rank, block: block)
        guard positions.contains(where: { graph.position(of: $0.key) != $0.value }) else { return }
        checkpoint()
        for (node, p) in positions { graph.setPosition(p, of: node) }
        changed()
    }

    public func canConnect(_ from: NodeID, _ to: NodeID) -> Bool { graph.canConnect(from, to) }

    @discardableResult
    public func connect(_ from: NodeID, _ to: NodeID, gain: Float = 1) -> Bool {
        guard graph.canConnect(from, to) else { return false }
        checkpoint()
        graph.connections.append(Connection(from, to, gain: gain))
        core?.setRouting(graph)
        machineSelection = .connection(from, to)
        changed()
        return true
    }

    public func disconnect(_ from: NodeID, _ to: NodeID) {
        guard let i = graph.connectionIndex(from, to) else { return }
        checkpoint()
        graph.connections.remove(at: i)
        core?.setRouting(graph)
        if machineSelection == .connection(from, to) { machineSelection = nil }
        changed()
    }

    // MARK: Vocoder

    /// Anzeige eines Effekt-Reglers – beim Vocoder-Träger mit dem Namen der Spur
    public func effectDisplay(_ kind: MachineKind, _ param: Int, _ u: Float) -> String {
        if kind == .vocoder, param == 0, case .track(let t) = VocoderCarrier(index: Int(kind.mapped(0, u))) {
            return "\(t + 1) · \(voices[t].name)"
        }
        return kind.display(param, u)
    }

    public func vocoderCarrier(slot: Int) -> VocoderCarrier {
        VocoderCarrier(index: Int(MachineKind.vocoder.mapped(0, effectParam(slot: slot, 0))))
    }

    public func setVocoderCarrier(slot: Int, _ carrier: VocoderCarrier) {
        guard graph.effect(slot)?.kind == .vocoder, vocoderCarrier(slot: slot) != carrier else { return }
        checkpoint()
        setEffectParam(slot: slot, 0, carrier.value)
    }

    /// Träger-Spur ist zusätzlich direkt zu hören (hat eigene Kabel)
    public func vocoderCarrierHeardDirectly(slot: Int) -> Bool {
        guard case .track(let t) = vocoderCarrier(slot: slot) else { return false }
        return !graph.outputs(of: .track(t)).isEmpty
    }

    /// Träger-Spur nur noch über den Vocoder hören: ihre Kabel entfernen (ein Rückgängig-Schritt)
    public func listenToCarrierOnlyThroughVocoder(slot: Int) {
        guard case .track(let t) = vocoderCarrier(slot: slot), vocoderCarrierHeardDirectly(slot: slot) else { return }
        checkpoint()
        graph.connections.removeAll { $0.from == .track(t) }
        core?.setRouting(graph)
        changed()
    }

    /// Spuren, die als Stimme am Vocoder in Frage kommen – Sprache zuerst
    public var vocoderVoiceCandidates: [Int] {
        visibleTracks.filter { voices[$0].generator == .speech } + visibleTracks.filter { voices[$0].generator != .speech }
    }

    public func setConnectionGain(_ from: NodeID, _ to: NodeID, _ gain: Float) {
        guard let i = graph.connectionIndex(from, to) else { return }
        graph.connections[i].gain = gain.clamped(to: 0...1.5)
        core?.setConnectionGain(index: i, graph.connections[i].gain)
        changed()
    }

    public func setMasterVolume(_ value: Float) {
        graph.masterVolume = value.clamped(to: 0...1)
        core?.setMasterVolume(graph.masterVolume)
        changed()
    }

    /// Auswahl in der Maschinen-Ansicht; eine Spur auszuwählen setzt auch den Tracker-Cursor.
    public func select(_ selection: MachineSelection?) {
        machineSelection = selection
        if case .node(.track(let t)) = selection { setCursor(track: t) }
    }

    /// Per Rahmen oder Gruppenklick markierte Maschinen in der Maschinen-Ansicht
    public var markedNodes: Set<NodeID> = []

    /// Löscht mehrere Maschinen auf einmal – ein Rückgängig-Schritt bringt alle zurück.
    public func deleteMachines(_ nodes: Set<NodeID>) {
        let doomed = nodes.filter { node in
            switch node {
            case .track(let t): voices.indices.contains(t) && voices[t].enabled
            case .effect(let s): graph.effectIndex(s) != nil
            case .lfo(let s): graph.lfoIndex(s) != nil
            case .master: false
            }
        }
        guard !doomed.isEmpty else { return }
        checkpoint()
        for node in doomed {
            switch node {
            case .track(let t): removeGenerator(track: t, undoable: false)
            case .effect(let s): removeEffect(slot: s, undoable: false)
            case .lfo(let s): removeLFO(slot: s, undoable: false)
            case .master: break
            }
        }
        markedNodes = []
        markedLanes = []
    }

    /// Im Arrangement markierte Spuren samt ihren Generatoren löschen
    public func deleteMarkedLanes() {
        deleteMachines(Set(markedLanes.map { lane in effectSlot(lane: lane).map(NodeID.effect) ?? .track(lane) }))
    }

    public func deleteSelection() {
        if markedNodes.count > 1 { deleteMachines(markedNodes); return }
        switch machineSelection {
        case .node(.effect(let slot)): removeEffect(slot: slot)
        case .node(.track(let t)): removeGenerator(track: t)
        case .node(.lfo(let slot)): removeLFO(slot: slot)
        case .connection(let a, let b): disconnect(a, b)
        default: break
        }
    }

    // MARK: Anzeige (direkt aus dem Kern, nicht beobachtet)

    public func playPosition(track: Int) -> Int { core?.position(track: track) ?? -1 }
    public var peak: Float { core?.peak ?? 0 }
    public func peak(_ node: NodeID) -> Float { core?.peak(node: node) ?? 0 }
    public func effectActive(slot: Int) -> Bool { core?.effectActive(slot: slot) ?? false }

    // MARK: Undo / Laden

    public func checkpoint() {
        undoStack.append(project)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateUndoFlags()
    }

    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        blockAnchor = nil  // Markierung passt nach dem Zurücksetzen nicht mehr
        apply(previous)
        updateUndoFlags()
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        blockAnchor = nil  // Markierung passt nach dem Zurücksetzen nicht mehr
        apply(next)
        updateUndoFlags()
    }

    public func load(_ project: Project) {
        checkpoint()
        apply(project)
    }

    private func apply(_ p: Project) {
        banks = p.banks
        editPatterns = p.editPatterns
        song = p.song
        if let sel = songSelection, song.region(track: sel.track, id: sel.id) == nil { songSelection = nil }
        playMode = p.playMode
        voices = p.voices
        graph = p.graph
        trackOrder = p.trackOrder
        trackGroups = p.trackGroups
        if let sel = machineSelection, !sel.isValid(in: graph) { machineSelection = nil }
        bpm = p.bpm
        swing = p.swing
        core?.load(p)
        clampCursor()
        changed()
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: Evolve & Autosave

    private func tick() {
        guard let core else { return }
        core.collectGarbage()
        live.update(from: core)
        guard isPlaying else { return }
        let row = core.rowCounter
        guard row >= 0 else { return }
        let bar = row / Int64(rowsPerBar)
        if bar != lastBar {
            if lastBar >= 0 { evolveStep() }
            lastBar = bar
        }
    }

    private func evolveStep() {
        for t in 0..<maxTracks where voices[t].evolve > 0 {
            var p = patterns[t]
            Generators.mutate(&p, amount: voices[t].evolve * 0.35, using: &rng)
            setPattern(track: t, p, undoable: false)
        }
    }

    private func changed() {
        guard autosaveURL != nil else { return }
        autosaveItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        autosaveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    public func saveNow() {
        guard let autosaveURL else { return }
        try? project.save(to: autosaveURL)
    }

    // MARK: Export

    /// `song`: rendert den Loop-Bereich des Songs (unabhängig vom aktuellen Modus).
    public func renderWAV(bars: Int, song: Bool = false) async throws -> URL {
        var snapshot = project
        var bars = bars
        if song {
            snapshot.playMode = .song
            bars = snapshot.song.loopEnd - snapshot.song.loopStart
        }
        return try await Task.detached(priority: .userInitiated) {
            try WAVExporter.render(project: snapshot, bars: bars)
        }.value
    }
}

/// Ausgewählte Region: Spur + ID
public struct SongSelection: Equatable, Hashable, Sendable {
    public var track: Int
    public var id: UUID
    public init(track: Int, id: UUID) {
        self.track = track
        self.id = id
    }
}

public enum PatternArea: String, CaseIterable, Sendable {
    case tracks, effects

    public var title: String { self == .tracks ? "Spuren" : "Effekte" }
}

public struct EffectCursor: Equatable, Sendable {
    public var slot = -1, param = 0, row = 0

    public init(slot: Int = -1, param: Int = 0, row: Int = 0) {
        self.slot = slot
        self.param = param
        self.row = row
    }
}

public enum Workspace: String, CaseIterable, Sendable {
    case pattern, machines, song

    public var title: String {
        switch self {
        case .pattern: "Pattern"
        case .song: "Song"
        case .machines: "Maschinen"
        }
    }
}

public enum MachineSelection: Equatable, Sendable {
    case node(NodeID)
    case connection(NodeID, NodeID)

    func involves(_ node: NodeID) -> Bool {
        switch self {
        case .node(let n): n == node
        case .connection(let a, let b): a == node || b == node
        }
    }

    func isValid(in graph: Graph) -> Bool {
        switch self {
        case .node(let n): graph.exists(n)
        case .connection(let a, let b): graph.connectionIndex(a, b) != nil
        }
    }
}
