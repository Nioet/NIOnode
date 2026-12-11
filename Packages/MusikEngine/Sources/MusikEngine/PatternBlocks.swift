import Foundation

/// Eine Stelle im Pattern-Raster
public struct TrackerSpot: Equatable, Sendable {
    public var track: Int, row: Int
    public init(track: Int, row: Int) {
        self.track = track
        self.row = row
    }
}

/// Markierter Bereich: Spuren in Anzeige-Reihenfolge und eine Zeilenspanne
public struct PatternBlock: Equatable, Sendable {
    public var tracks: [Int]
    public var rows: ClosedRange<Int>
}

/// Kopierter Bereich: je Spalte die Zellen von oben nach unten
public struct PatternClip: Equatable, Sendable {
    public var columns: [[Cell]]
    public var height: Int { columns.map(\.count).max() ?? 0 }
}

/// Buzz-artige Blockbearbeitung: markieren, kopieren, ausschneiden, einfügen, verschieben, transponieren.
/// Jede Aktion ist ein Rückgängig-Schritt.
extension Session {
    /// Aktuelle Blockauswahl (Anker bis Cursor) – nil, wenn nichts markiert ist
    public var block: PatternBlock? {
        guard let a = blockAnchor else { return nil }
        let cols = trackerColumns
        guard let i = cols.firstIndex(of: a.track), let j = cols.firstIndex(of: cursorTrack) else { return nil }
        return PatternBlock(tracks: Array(cols[min(i, j)...max(i, j)]),
                            rows: min(a.row, cursorRow)...max(a.row, cursorRow))
    }

    /// Markierung beginnen (falls noch keine besteht) – danach bewegt sich nur der Cursor
    public func beginBlock() {
        if blockAnchor == nil { blockAnchor = TrackerSpot(track: cursorTrack, row: cursorRow) }
    }

    public func clearBlockSelection() { blockAnchor = nil }

    /// Bereich markieren: Anker in die eine Ecke, Cursor in die andere
    public func selectBlock(from: TrackerSpot, to: TrackerSpot) {
        blockAnchor = from
        setCursor(track: to.track, row: to.row)
    }

    /// ⌘A: erst die ganze Spur, beim zweiten Mal alle Spuren
    public func selectAllInPattern() {
        let cols = trackerColumns
        guard !cols.isEmpty else { return }
        let len = patterns[cursorTrack].length
        let wholeTrack = PatternBlock(tracks: [cursorTrack], rows: 0...(len - 1))
        if block == wholeTrack, cols.count > 1 {
            let longest = cols.map { patterns[$0].length }.max() ?? len
            // der Anker wird nicht auf die Spurlänge gekürzt – so umfasst der Block auch die längste Spur
            blockAnchor = TrackerSpot(track: cols[cols.count - 1], row: longest - 1)
            setCursor(track: cols[0], row: 0)
        } else {
            blockAnchor = TrackerSpot(track: cursorTrack, row: len - 1)
            setCursor(row: 0)
        }
    }

    /// Ausgewählter Block oder – ohne Markierung – die Zeile unter dem Cursor
    private var blockOrCursor: PatternBlock {
        block ?? PatternBlock(tracks: [cursorTrack], rows: cursorRow...cursorRow)
    }

    private func clip(of b: PatternBlock) -> PatternClip {
        PatternClip(columns: b.tracks.map { t in
            let p = patterns[t]
            return b.rows.map { $0 < p.length ? p.cells[$0] : .empty }
        })
    }

    @discardableResult
    public func copyBlock() -> PatternClip {
        let c = clip(of: blockOrCursor)
        patternClip = c
        return c
    }

    public func cutBlock() {
        copyBlock()
        clearBlock()
    }

    /// Alle Zellen im Block leeren
    public func clearBlock() {
        let b = blockOrCursor
        writeBlock(b, undoable: true) { _, _, cell in cell = .empty }
    }

    /// Zwischenablage am Cursor einfügen; der eingefügte Bereich ist danach markiert
    public func pasteBlock() {
        guard let c = patternClip, c.height > 0 else { return }
        checkpoint()
        let placed = place(c, track: cursorTrack, row: cursorRow)
        if let placed { select(placed) }
    }

    /// Block um Zeilen/Spalten verschieben (⌥+Pfeile); Ziel wird überschrieben
    public func moveBlock(rows dr: Int, columns dc: Int) {
        let b = blockOrCursor
        let cols = trackerColumns
        guard let first = cols.firstIndex(of: b.tracks[0]) else { return }
        let newFirst = first + dc
        let newTop = b.rows.lowerBound + dr
        guard newFirst >= 0, newFirst + b.tracks.count <= cols.count, newTop >= 0 else { return }
        let lengths = cols[newFirst..<(newFirst + b.tracks.count)].map { patterns[$0].length }
        guard newTop < (lengths.max() ?? 0) else { return }
        let c = clip(of: b)
        checkpoint()
        writeBlock(b, undoable: false) { _, _, cell in cell = .empty }
        if let placed = place(c, track: cols[newFirst], row: newTop) { select(placed) }
    }

    /// Block direkt darunter wiederholen (⌘D); die Kopie ist danach markiert
    public func duplicateBlock() {
        let b = blockOrCursor
        let c = clip(of: b)
        let top = b.rows.upperBound + 1
        guard b.tracks.contains(where: { top < patterns[$0].length }) else { return }
        checkpoint()
        if let placed = place(c, track: b.tracks[0], row: top) { select(placed) }
    }

    /// Tonhöhe aller Schläge im Block verschieben (⌘↑/↓, mit Shift eine Oktave)
    public func transposeBlock(_ semitones: Int) {
        writeBlock(blockOrCursor, undoable: true) { _, _, cell in
            if cell.hasTrigger { cell.pitch = (cell.pitch + semitones).clamped(to: Cell.pitchRange) }
        }
    }

    /// Lautstärke der Schläge zwischen erstem und letztem Schlag jeder Spalte linear verlaufen lassen (⌘I)
    public func interpolateBlock() {
        let b = blockOrCursor
        var ramps: [Int: (Int, Int, Int, Int)] = [:]
        for t in b.tracks {
            let p = patterns[t]
            let hits = b.rows.filter { $0 < p.length && p.cells[$0].hasTrigger }
            guard let lo = hits.first, let hi = hits.last, hi > lo else { continue }
            ramps[t] = (lo, hi, p.cells[lo].velocity, p.cells[hi].velocity)
        }
        guard !ramps.isEmpty else { return }
        writeBlock(b, undoable: true) { t, row, cell in
            guard let (lo, hi, v0, v1) = ramps[t], cell.hasTrigger, row > lo, row < hi else { return }
            let f = Double(row - lo) / Double(hi - lo)
            cell.velocity = max(1, Int((Double(v0) + (Double(v1) - Double(v0)) * f).rounded()))
        }
    }

    // MARK: Helfer

    private func select(_ b: PatternBlock) {
        blockAnchor = TrackerSpot(track: b.tracks[b.tracks.count - 1], row: b.rows.upperBound)
        setCursor(track: b.tracks[0], row: b.rows.lowerBound)
    }

    /// Zellen ab (track,row) nach rechts über die sichtbaren Spuren schreiben, je Spur auf ihre Länge gekürzt
    private func place(_ c: PatternClip, track: Int, row: Int) -> PatternBlock? {
        let cols = trackerColumns
        guard let start = cols.firstIndex(of: track) else { return nil }
        var used: [Int] = []
        for (k, column) in c.columns.enumerated() where start + k < cols.count {
            let t = cols[start + k]
            var p = patterns[t]
            for (i, cell) in column.enumerated() where row + i < p.length {
                p.cells[row + i] = cell.sanitized()
            }
            setPattern(track: t, p, undoable: false)
            used.append(t)
        }
        guard !used.isEmpty else { return nil }
        return PatternBlock(tracks: used, rows: row...(row + c.height - 1))
    }

    private func writeBlock(_ b: PatternBlock, undoable: Bool, _ edit: (Int, Int, inout Cell) -> Void) {
        var changedPatterns: [(Int, TrackPattern)] = []
        for t in b.tracks {
            var p = patterns[t]
            for row in b.rows where row < p.length {
                var cell = p.cells[row]
                edit(t, row, &cell)
                p.cells[row] = cell.sanitized()
            }
            if p != patterns[t] { changedPatterns.append((t, p)) }
        }
        guard !changedPatterns.isEmpty else { return }
        if undoable { checkpoint() }
        for (t, p) in changedPatterns { setPattern(track: t, p, undoable: false) }
    }

    // MARK: Zugeklappte Gruppen

    /// Alle Mitglieder einer Gruppe auf eine Länge bringen; beim Verlängern wird der Inhalt aus `base` wiederholt
    public func resizeGroup(_ id: UUID, length: Int, base: [Int: TrackPattern]) {
        let len = length.clamped(to: 1...maxRows)
        for t in members(of: id) {
            let src = base[t] ?? patterns[t]
            var p = src
            p.length = len
            if len > src.length {
                for r in src.length..<len { p.cells[r] = src.cells[r % src.length] }
            }
            setPattern(track: t, p, undoable: false)
        }
    }
}
