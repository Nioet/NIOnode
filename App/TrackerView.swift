import MusikEngine
import SwiftUI
#if os(macOS)
import AppKit
#endif

private typealias M = TrackerMetrics

/// Buzz-artiger Pattern-Editor: Spalten = Spuren, Zeilen = 16tel.
/// Jede Spur ist so lang wie ihr TrackPattern – Polymetrik wird direkt sichtbar.
struct TrackerView: View {
    @Environment(Session.self) private var session
    @FocusState private var focused: Bool
    @State private var entry = Entry()

    /// Laufende Zifferneingabe (z. B. erst "C", dann "0" für Velocity C0)
    struct Entry: Equatable {
        var track = -1, row = -1, field = -1
        var digits: [Int] = []
        var negative = false
    }

    @State private var rowDrag: RowDrag?

    var body: some View {
        let slots = session.trackerSlots
        let width = M.totalWidth(columns: slots.count)
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                // Köpfe und Raster scrollen gemeinsam seitwärts – so bleiben die Spalten immer bündig
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Spurköpfe außerhalb des Tastatur-Bereichs: Umbenennen tippt sonst ins Raster
                        TrackHeaderView(drag: $rowDrag)
                            .background(alignment: .topLeading) {  // Scroll-Anker je Spalte
                                ForEach(Array(slots.enumerated()), id: \.element) { i, slot in
                                    Color.clear.frame(width: M.trackWidth, height: 1)
                                        .padding(.leading, M.trackX(i))
                                        .id(slot)
                                }
                            }
                        Divider()
                        ScrollView(.vertical) {
                            ZStack(alignment: .topLeading) {
                                TrackerColumns(drag: rowDrag)
                                TrackerOverlay(drag: rowDrag)
                                PatternLengthHandles(drag: rowDrag)
                                VStack(spacing: 0) {  // Scroll-Anker je Zeile – in der Cursor-Spalte, damit nichts seitwärts springt
                                    ForEach(0..<maxRows, id: \.self) { row in
                                        Color.clear.frame(width: M.columnWidth, height: M.rowHeight).id(row)
                                    }
                                }
                                .padding(.leading, M.trackX(max(0, slots.firstIndex(of: .lane(session.cursorTrack)) ?? 0)))
                                .allowsHitTesting(false)
                            }
                            .frame(width: width, height: M.totalHeight, alignment: .topLeading)
                            .coordinateSpace(.named(PatternLengthHandles.space))
                            .contentShape(Rectangle())
                            .gesture(blockDrag.exclusively(before: SpatialTapGesture().onEnded { tap(at: $0.location) }))
                            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { doubleTap(at: $0.location) })
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .focusable()
                        .focused($focused)
                        .focusEffectDisabled()
                        .onKeyPress(phases: [.down, .repeat], action: handleKey)
                    }
                    .frame(minWidth: width + 40, alignment: .leading)
                    .containerRelativeFrame(.horizontal, alignment: .leading) { w, _ in max(w, width + 40) }
                }
                .scrollIndicators(.visible)
                .onChange(of: session.cursorRow) { _, row in proxy.scrollTo(row) }
                .onChange(of: session.cursorTrack) { _, t in
                    if let slot = session.trackerSlots.first(where: { $0 == .lane(t) }) { proxy.scrollTo(slot) }
                }
            }
            StatusLine(field: TrackerField(rawValue: session.cursorField) ?? .velocity,
                       editStep: session.editStep, octave: session.editOctave,
                       melodic: session.voices[session.cursorTrack].generator.isMelodic, focused: focused)
                .onTapGesture { focused = true }
        }
        .background(Theme.background)
        .onAppear { focused = true }
    }

    /// Doppelklick auf eine zugeklappte Gruppe klappt sie auf
    private func doubleTap(at point: CGPoint) {
        let slots = session.trackerSlots
        guard let i = M.slotIndex(atX: point.x, count: slots.count), case .group(let id) = slots[i],
              let g = session.group(id: id) else { return }
        withAnimation(.easeInOut(duration: 0.18)) { session.setGroupCollapsed(id, !g.collapsed) }
    }

    // MARK: Maus

    private func tap(at point: CGPoint) {
        focused = true
        guard let hit = M.hit(point, slots: session.trackerSlots), hit.row < session.patterns[hit.track].length else { return }
        let sameCell = hit.track == session.cursorTrack && hit.row == session.cursorRow
            && hit.field.rawValue == session.cursorField
        #if os(macOS)
        let shift = NSEvent.modifierFlags.contains(.shift)
        #else
        let shift = false
        #endif
        if shift {  // Shift-Klick: Block bis hierher aufziehen
            session.beginBlock()
            session.setCursor(track: hit.track, row: hit.row)
            entry = Entry()
            return
        }
        session.clearBlockSelection()
        session.setCursor(track: hit.track, row: hit.row, field: hit.field.rawValue)
        entry = Entry()
        // Zweiter Klick auf die Velocity-Spalte schaltet den Trigger um.
        if sameCell && hit.field == .velocity { toggleTrigger(advance: false) }
    }

    // MARK: Tastatur

    private var field: TrackerField { TrackerField(rawValue: session.cursorField) ?? .velocity }

    /// Maus ziehen markiert einen Block über Zeilen und Spuren
    private var blockDrag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                focused = true
                let slots = session.trackerSlots
                guard let a = M.hit(v.startLocation, slots: slots),
                      let b = M.hit(CGPoint(x: v.location.x, y: max(0, v.location.y)), slots: slots) else { return }
                entry = Entry()
                session.selectBlock(from: TrackerSpot(track: a.track, row: a.row),
                                    to: TrackerSpot(track: b.track, row: b.row))
            }
    }

    /// ⌘-Kürzel und ⌥-Pfeile für Blöcke (wie in Buzz); true, wenn verarbeitet
    private func handleBlockKey(_ press: KeyPress) -> Bool {
        let mods = press.modifiers
        if mods.contains(.command) {
            switch press.key {
            case .upArrow: session.transposeBlock(mods.contains(.shift) ? 12 : 1); return true
            case .downArrow: session.transposeBlock(mods.contains(.shift) ? -12 : -1); return true
            default: break
            }
            switch press.characters.lowercased() {
            case "c": session.copyBlock()
            case "x": session.cutBlock()
            case "v": session.pasteBlock()
            case "a": session.selectAllInPattern()
            case "d": session.duplicateBlock()
            case "i": session.interpolateBlock()
            default: return false
            }
            entry = Entry()
            return true
        }
        if mods.contains(.option) {
            switch press.key {
            case .upArrow: session.moveBlock(rows: -1, columns: 0)
            case .downArrow: session.moveBlock(rows: 1, columns: 0)
            case .leftArrow: session.moveBlock(rows: 0, columns: -1)
            case .rightArrow: session.moveBlock(rows: 0, columns: 1)
            default: return false
            }
            entry = Entry()
            return true
        }
        if mods.contains(.shift) {
            switch press.key {
            case .upArrow: session.beginBlock(); moveRow(-1, keepBlock: true)
            case .downArrow: session.beginBlock(); moveRow(1, keepBlock: true)
            case .leftArrow: session.beginBlock(); moveTrack(-1, keepBlock: true)
            case .rightArrow: session.beginBlock(); moveTrack(1, keepBlock: true)
            case .pageUp: session.beginBlock(); moveRow(-16, keepBlock: true)
            case .pageDown: session.beginBlock(); moveRow(16, keepBlock: true)
            case .home: session.beginBlock(); setRow(0, keepBlock: true)
            case .end: session.beginBlock(); setRow(session.patterns[session.cursorTrack].length - 1, keepBlock: true)
            default: return false
            }
            return true
        }
        if press.key == .escape, session.blockAnchor != nil {
            session.clearBlockSelection()
            return true
        }
        return false
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        if handleBlockKey(press) { return .handled }
        if press.modifiers.contains(.command) { return .ignored }
        // Entf/Rückschritt bei markiertem Block: den ganzen Block leeren
        if session.blockAnchor != nil, press.key == .delete || press.key == .deleteForward || press.characters == "\u{8}" {
            session.clearBlock()
            return .handled
        }
        #if os(macOS)
        if session.blockAnchor != nil, let event = NSApp.currentEvent, event.type == .keyDown,
           event.keyCode == 51 || event.keyCode == 117 {
            session.clearBlock()
            return .handled
        }
        #endif
        // Rückschritt / Entf nach physischer Taste – je nach Tastatur kommt sonst \u{7F} oder \u{8} an
        #if os(macOS)
        if let event = NSApp.currentEvent, event.type == .keyDown {
            if event.keyCode == 51 { clearRow(); return .handled }
            if event.keyCode == 117 { clearField(); return .handled }
        }
        #endif
        if press.characters == "\u{8}" { clearRow(); return .handled }
        switch press.key {
        case .upArrow: moveRow(-1)
        case .downArrow: moveRow(1)
        case .leftArrow: moveField(-1)
        case .rightArrow: moveField(1)
        case .pageUp: moveRow(-16)
        case .pageDown: moveRow(16)
        case .home: setRow(0)
        case .end: setRow(session.patterns[session.cursorTrack].length - 1)
        case .tab: moveTrack(press.modifiers.contains(.shift) ? -1 : 1)
        case .space: session.togglePlay()
        case .return: toggleTrigger(advance: true)
        case .delete: clearRow()
        case .deleteForward: clearField()
        default:
            guard let ch = press.characters.lowercased().first else { return .ignored }
            switch ch {
            case ".": clearField()
            case "-": toggleSign()
            case "<": session.editStep = max(0, session.editStep - 1)
            case ">": session.editStep = min(16, session.editStep + 1)
            case "*": session.editOctave = min(6, session.editOctave + 1)
            case "/": session.editOctave = max(0, session.editOctave - 1)
            default:
                if let semi = pianoSemitone(ch), wantsNote(ch) {
                    enterNote(semi)
                    return .handled
                }
                guard let digit = ch.hexDigitValue else { return .ignored }
                enterDigit(digit)
            }
        }
        return .handled
    }

    // MARK: Noten

    /// Halbton ab C für eine Klaviertaste (nach physischer Taste, damit QWERTZ und QWERTY gleich liegen)
    private func pianoSemitone(_ ch: Character) -> Int? {
        #if os(macOS)
        if let event = NSApp.currentEvent, event.type == .keyDown {
            return Note.keyCodeSemitones[event.keyCode]
        }
        #endif
        return Note.characterSemitones[ch]
    }

    /// Wird die Taste als Note gelesen? In der Tonhöhen-Spalte immer (bei Drums nur Buchstaben, Ziffern bleiben Zahlen);
    /// beim Bass-Synth auch in anderen Spalten, wenn der Buchstabe dort sonst nichts bedeutet.
    private func wantsNote(_ ch: Character) -> Bool {
        let melodic = session.voices[session.cursorTrack].generator.isMelodic
        if field == .pitch { return melodic || ch.isLetter }
        guard melodic, ch.isLetter else { return false }
        return !(field.isHex && ch.isHexDigit)
    }

    private func enterNote(_ semitone: Int) {
        entry = Entry()
        let t = session.cursorTrack, r = session.cursorRow
        let pitch = ((session.editOctave + 1) * 12 + semitone - Note.base).clamped(to: Cell.pitchRange)
        session.editCell(track: t, row: r) { c in
            c.pitch = pitch
            if !c.hasTrigger { c.velocity = 0xC0 }
        }
        if !session.isPlaying {
            session.audition(track: t, velocity: session.patterns[t].cells[r].velocity, pitch: pitch)
        }
        advance()
    }

    private func moveRow(_ delta: Int, keepBlock: Bool = false) {
        let len = session.patterns[session.cursorTrack].length
        // beim Markieren nicht umbrechen – der Block soll nicht plötzlich das ganze Pattern umfassen
        let row = keepBlock ? (session.cursorRow + delta).clamped(to: 0...(len - 1))
                            : ((session.cursorRow + delta) % len + len) % len
        setRow(row, keepBlock: keepBlock)
    }

    private func setRow(_ row: Int, keepBlock: Bool = false) {
        entry = Entry()
        if !keepBlock { session.clearBlockSelection() }
        session.setCursor(row: row)
    }

    private func moveField(_ delta: Int) {
        entry = Entry()
        session.clearBlockSelection()
        var f = session.cursorField + delta
        let cols = session.trackerColumns
        guard !cols.isEmpty else { return }
        var c = cols.firstIndex(of: session.cursorTrack) ?? 0
        let count = TrackerField.allCases.count
        if f < 0 { f = count - 1; c -= 1 }
        if f >= count { f = 0; c += 1 }
        session.setCursor(track: cols[(c + cols.count) % cols.count], field: f)
    }

    /// Nächste/vorige sichtbare Spur (gelöschte Generatoren werden übersprungen)
    private func moveTrack(_ delta: Int, keepBlock: Bool = false) {
        entry = Entry()
        if !keepBlock { session.clearBlockSelection() }
        let cols = session.trackerColumns
        guard !cols.isEmpty else { return }
        let c = cols.firstIndex(of: session.cursorTrack) ?? 0
        let next = keepBlock ? (c + delta).clamped(to: 0...(cols.count - 1)) : (c + delta + cols.count) % cols.count
        session.setCursor(track: cols[next])
    }

    private func advance() {
        if session.editStep > 0 { moveRow(session.editStep) } else { entry = Entry() }
    }

    private func toggleTrigger(advance shouldAdvance: Bool) {
        let t = session.cursorTrack, r = session.cursorRow
        session.editCell(track: t, row: r) { c in
            c.velocity = c.hasTrigger ? 0 : 0xC0
        }
        let cell = session.patterns[t].cells[r]
        if cell.hasTrigger, !session.isPlaying {
            session.audition(track: t, velocity: cell.velocity, pitch: cell.pitch)
        }
        if shouldAdvance { advance() }
    }

    /// Rückschritt: ganze Zeile leeren (Trigger, Note, Chance, Ratchet, Timing)
    private func clearRow() {
        entry = Entry()
        session.editCell(track: session.cursorTrack, row: session.cursorRow) { $0 = .empty }
        advance()
    }

    private func clearField() {
        let f = field
        session.editCell(track: session.cursorTrack, row: session.cursorRow) { f.clear(&$0) }
        advance()
    }

    private func toggleSign() {
        let f = field
        guard f.isSigned else { return }
        let t = session.cursorTrack, r = session.cursorRow
        if entry.track == t && entry.row == r && entry.field == f.rawValue {
            entry.negative.toggle()
        }
        session.editCell(track: t, row: r) { c in f.apply(-f.value(of: c), to: &c) }
    }

    private func enterDigit(_ digit: Int) {
        let f = field
        if !f.isHex && digit > 9 { return }
        let t = session.cursorTrack, r = session.cursorRow
        if entry.track != t || entry.row != r || entry.field != f.rawValue {
            entry = Entry(track: t, row: r, field: f.rawValue)
        }
        entry.digits.append(digit)
        let base = f.isHex ? 16 : 10
        var value = entry.digits.reduce(0) { $0 * base + $1 }
        if f.isSigned && entry.negative { value = -value }

        session.editCell(track: t, row: r, undoable: entry.digits.count == 1) { f.apply(value, to: &$0) }

        if entry.digits.count >= f.maxDigits {
            let cell = session.patterns[t].cells[r]
            if f == .velocity, cell.hasTrigger, !session.isPlaying {
                session.audition(track: t, velocity: cell.velocity, pitch: cell.pitch)
            }
            advance()
        }
    }
}

#if DEBUG
extension TrackerView {
    /// Nur für Debug-Snapshots: Raster ohne ScrollView.
    static func debugGrid(session: Session) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TrackHeaderView(drag: .constant(nil))
            ZStack(alignment: .topLeading) {
                TrackerColumns(drag: nil)
                TrackerOverlay(drag: nil)
            }
            .frame(height: TrackerMetrics.rowHeight * 34, alignment: .top)
            .clipped()
        }
        .environment(session)
    }
}
#endif

// MARK: - Statisches Raster (zeichnet nur neu, wenn sich Patterns ändern)

/// Das Raster: Zeilennummern und je Platz eine eigene Spalte – so kann jede Spalte beim Ziehen mitwandern.
private struct TrackerColumns: View {
    @Environment(Session.self) private var session
    let drag: RowDrag?

    var body: some View {
        let slots = session.trackerSlots
        ZStack(alignment: .topLeading) {
            RowNumbers().equatable()
            ForEach(Array(slots.enumerated()), id: \.element) { i, slot in
                let shift = drag?.shift(slot, unit: M.trackWidth, in: session) ?? 0
                let lifted = drag?.carries(slot, in: session) == true
                Group {
                    switch slot {
                    case .lane(let t):
                        TrackerGrid(pattern: session.patterns[t], melodic: session.voices[t].generator.isMelodic,
                                    tint: session.group(of: t)?.swiftColor).equatable()
                    case .group(let id):
                        let members = session.members(of: id)
                        GroupColumn(patterns: members.map { session.patterns[$0] },
                                    color: session.group(id: id)?.swiftColor ?? .gray).equatable()
                    }
                }
                .frame(width: M.columnWidth, height: M.totalHeight)
                .shadow(color: .black.opacity(lifted ? 0.6 : 0), radius: lifted ? 8 : 0)
                .offset(x: M.trackX(i) + shift)
                .zIndex(lifted ? 10 : 0)
                .animation(lifted ? nil : .easeInOut(duration: 0.16), value: shift)
            }
        }
        .frame(width: M.totalWidth(columns: slots.count), height: M.totalHeight, alignment: .topLeading)
    }
}

/// Griff am unteren Ende jeder Spalte: nach unten/oben ziehen verlängert/kürzt das Pattern, in 4er-Schritten.
private struct PatternLengthHandles: View {
    @Environment(Session.self) private var session
    let drag: RowDrag?
    static let space = "trackerGrid"
    @State private var active: (track: Int, start: Int, saved: Bool)?

    var body: some View {
        let slots = session.trackerSlots
        ZStack(alignment: .topLeading) {
            ForEach(Array(slots.enumerated()), id: \.element) { i, slot in
                if case .lane(let t) = slot, drag?.carries(slot, in: session) != true {
                    handle(t)
                        .offset(x: M.trackX(i), y: M.rowY(session.patterns[t].length) - 6)
                }
                if case .group(let id) = slot, drag?.carries(slot, in: session) != true {
                    let longest = session.members(of: id).map { session.patterns[$0].length }.max() ?? 16
                    GroupLengthHandle(id: id)
                        .offset(x: M.trackX(i), y: M.rowY(longest) - 6)
                }
            }
        }
        .frame(width: M.totalWidth(columns: slots.count), height: M.totalHeight, alignment: .topLeading)
    }

    private func handle(_ t: Int) -> some View {
        let dragging = active?.track == t
        return ZStack {
            Color.clear
            Capsule()
                .fill(Theme.accent.opacity(dragging ? 0.95 : 0.55))
                .frame(width: 30, height: 4)
        }
        .frame(width: M.columnWidth, height: 12)
        .contentShape(Rectangle())
        .overlay(alignment: .trailing) {
            if dragging {
                Text("\(session.patterns[t].length)")
                    .font(Theme.monoSmall)
                    .padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Theme.accent))
                    .foregroundStyle(.black)
                    .padding(.trailing, 4)
            }
        }
        #if os(macOS)
        .onHover { inside in (inside ? NSCursor.resizeUpDown : NSCursor.arrow).set() }
        #endif
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .onChanged { v in
                    if active?.track != t { active = (t, session.patterns[t].length, false) }
                    guard let a = active else { return }
                    let rows = Double(a.start) + Double(v.translation.height / M.rowHeight)
                    let length = (Int((rows / 4).rounded()) * 4).clamped(to: 4...(maxRows / 4 * 4))
                    guard length != session.patterns[t].length else { return }
                    if !a.saved { session.checkpoint(); active?.saved = true }  // ein Rückgängig-Schritt je Zug
                    session.setLength(track: t, length, undoable: false)
                }
                .onEnded { _ in active = nil }
        )
        .help("Ziehen: Pattern verlängern oder kürzen (rastet in 4er-Schritten ein)")
    }
}

/// Griff unter einer zugeklappten Gruppe: ziehen verlängert alle Mitglieder und wiederholt ihren Inhalt
private struct GroupLengthHandle: View {
    @Environment(Session.self) private var session
    let id: UUID
    @State private var start: (length: Int, base: [Int: TrackPattern], saved: Bool)?

    var body: some View {
        let members = session.members(of: id)
        let longest = members.map { session.patterns[$0].length }.max() ?? 16
        ZStack {
            Color.clear
            Capsule()
                .fill((session.group(id: id)?.swiftColor ?? Theme.accent).opacity(start != nil ? 0.95 : 0.6))
                .frame(width: 30, height: 4)
        }
        .frame(width: M.columnWidth, height: 12)
        .contentShape(Rectangle())
        .overlay(alignment: .trailing) {
            if start != nil {
                Text("\(longest)")
                    .font(Theme.monoSmall)
                    .padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Theme.accent))
                    .foregroundStyle(.black)
                    .padding(.trailing, 4)
            }
        }
        #if os(macOS)
        .onHover { inside in (inside ? NSCursor.resizeUpDown : NSCursor.arrow).set() }
        #endif
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(PatternLengthHandles.space))
                .onChanged { v in
                    if start == nil {
                        start = (longest, Dictionary(uniqueKeysWithValues: members.map { ($0, session.patterns[$0]) }), false)
                    }
                    guard let s = start else { return }
                    let rows = Double(s.length) + Double(v.translation.height / M.rowHeight)
                    let length = (Int((rows / 4).rounded()) * 4).clamped(to: 4...(maxRows / 4 * 4))
                    guard members.contains(where: { session.patterns[$0].length != length }) else { return }
                    if !s.saved { session.checkpoint(); start?.saved = true }  // ein Rückgängig-Schritt je Zug
                    session.resizeGroup(id, length: length, base: s.base)
                }
                .onEnded { _ in start = nil }
        )
        .help("Ziehen: alle Spuren der Gruppe verlängern – der vorhandene Inhalt wird wiederholt (4er-Schritte)")
    }
}

/// Zeilennummern links (zeichnet nie neu)
private struct RowNumbers: View, Equatable {
    var body: some View {
        Canvas(rendersAsynchronously: false) { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.background))
            for row in 0..<maxRows {
                let number = Text(String(format: "%02d", row))
                    .font(Theme.mono)
                    .foregroundColor(row % 4 == 0 ? Theme.rowNumber.opacity(1.6) : Theme.rowNumber)
                ctx.draw(number, at: CGPoint(x: 6, y: M.rowY(row) + M.rowHeight / 2), anchor: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Zugeklappte Gruppe: je Mitglied ein schmaler Streifen mit seinen Schlägen (wie die Gruppenzeile im Song)
private struct GroupColumn: View, Equatable {
    let patterns: [TrackPattern]
    let color: Color

    var body: some View {
        Canvas(rendersAsynchronously: false) { ctx, _ in
            let n = max(1, patterns.count)
            let longest = patterns.map(\.length).max() ?? 0
            let stripe = min(12, (M.columnWidth - 8) / CGFloat(n))
            let left = (M.columnWidth - stripe * CGFloat(n)) / 2
            for row in 0..<longest {
                let y = M.rowY(row)
                let shade = row % 16 == 0 ? Theme.barRow : (row % 4 == 0 ? Theme.beatRow : Theme.column)
                ctx.fill(Path(CGRect(x: 0, y: y, width: M.columnWidth, height: M.rowHeight)), with: .color(shade))
                ctx.fill(Path(CGRect(x: 0, y: y, width: M.columnWidth, height: M.rowHeight)), with: .color(color.opacity(Theme.groupTint)))
                for (k, p) in patterns.enumerated() where row < p.length {
                    let cell = p.cells[row]
                    let rect = CGRect(x: left + CGFloat(k) * stripe + 1, y: y + 2, width: stripe - 2, height: M.rowHeight - 4)
                    if cell.hasTrigger {
                        let v = 0.35 + 0.65 * Double(cell.velocity) / 255
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color.opacity(v)))
                    } else {
                        ctx.fill(Path(CGRect(x: rect.midX - 0.5, y: rect.midY - 0.5, width: 1, height: 1)),
                                 with: .color(Theme.dot))
                    }
                }
            }
            let end = Path(CGRect(x: 0, y: M.rowY(longest), width: M.columnWidth, height: 1.5))
            ctx.fill(end, with: .color(color.opacity(0.6)))
        }
    }
}

/// Eine Spur-Spalte (zeichnet nur neu, wenn sich ihr Pattern ändert)
private struct TrackerGrid: View, Equatable {
    let pattern: TrackPattern
    var melodic = false
    /// Gruppenfarbe: zieht sich als Hintergrund über alle Mitglieder
    var tint: Color?

    var body: some View {
        Canvas(rendersAsynchronously: false) { ctx, _ in
            for row in 0..<pattern.length {
                let y = M.rowY(row)
                let shade = row % 16 == 0 ? Theme.barRow : (row % 4 == 0 ? Theme.beatRow : Theme.column)
                let rect = CGRect(x: 0, y: y, width: M.columnWidth, height: M.rowHeight)
                ctx.fill(Path(rect), with: .color(shade))
                if let tint { ctx.fill(Path(rect), with: .color(tint.opacity(Theme.groupTint))) }
                ctx.draw(Text(Self.rowText(pattern.cells[row], melodic: melodic)),
                         at: CGPoint(x: 3, y: y + M.rowHeight / 2), anchor: .leading)
                // Schritt-Werte: orangener Balken am rechten Rand, je Wert ein Stück höher
                let locks = pattern.cells[row].locks.count
                if locks > 0 {
                    let h = M.rowHeight * CGFloat(locks) / CGFloat(Cell.maxLocks)
                    let mark = CGRect(x: M.columnWidth - 4, y: y + M.rowHeight - h, width: 3, height: h)
                    ctx.fill(Path(roundedRect: mark, cornerRadius: 1), with: .color(Theme.accent))
                }
            }
            // Pattern-Ende markieren
            let line = Path(CGRect(x: 0, y: M.rowY(pattern.length), width: M.columnWidth, height: 1.5))
            ctx.fill(line, with: .color(Theme.accent.opacity(0.5)))
        }
    }

    static func rowText(_ cell: Cell, melodic: Bool = false) -> AttributedString {
        var result = AttributedString()
        for field in TrackerField.allCases {
            let s = field.text(for: cell, melodic: melodic)
            var part = AttributedString(s)
            let isDefault = s.allSatisfy { $0 == "·" || $0 == " " }
            part.foregroundColor = isDefault ? Theme.dot : field.color.opacity(cell.hasTrigger ? 1 : 0.45)
            result += part
            if field != .offset { result += AttributedString(" ") }
        }
        result.font = Theme.mono
        return result
    }
}

// MARK: - Bewegliche Ebene: Playheads, Cursor, ausgewählte Spur

private struct TrackerOverlay: View {
    @Environment(Session.self) private var session
    let drag: RowDrag?

    var body: some View {
        let lengths = session.patterns.map(\.length)
        let cursorTrack = session.cursorTrack
        let cursorRow = session.cursorRow
        let field = TrackerField(rawValue: session.cursorField) ?? .velocity
        let playing = session.isPlaying
        let block = session.block
        // außerhalb des Canvas lesen, damit neu gezeichnet wird; Playhead nur, wenn das angezeigte Pattern spielt
        let positions = (0..<maxTracks).map { t in
            session.live.playingPatterns[t] == session.editPatterns[t] ? session.live.positions[t] : -1
        }
        let slots = session.trackerSlots
        let cursorCol = slots.firstIndex(of: .lane(cursorTrack)) ?? -1
        // Beim Ziehen wandern Cursor und Playheads mit ihrer Spalte
        let x: (Int) -> CGFloat = { col in
            M.trackX(col) + (drag?.shift(slots[col], unit: M.trackWidth, in: session) ?? 0)
        }
        let fieldX: (Int, TrackerField) -> CGFloat = { col, f in x(col) + 3 + CGFloat(f.charOffset) * M.charWidth }

        Group {
            Canvas { ctx, _ in
                // ausgewählte Spur leicht einfärben
                guard cursorCol >= 0 else { return }
                let sel = CGRect(x: x(cursorCol), y: 0, width: M.columnWidth,
                                 height: M.rowY(lengths[cursorTrack]))
                ctx.fill(Path(sel), with: .color(Theme.accent.opacity(0.05)))

                if playing {
                    for (col, slot) in slots.enumerated() {
                        guard let t = slot.lane else { continue }
                        let pos = positions[t]
                        guard pos >= 0, pos < lengths[t] else { continue }
                        let rect = CGRect(x: x(col), y: M.rowY(pos), width: M.columnWidth, height: M.rowHeight)
                        ctx.fill(Path(rect), with: .color(Theme.playhead))
                        ctx.fill(Path(CGRect(x: x(col), y: M.rowY(pos), width: 2, height: M.rowHeight)),
                                 with: .color(Theme.accent))
                    }
                }

                // markierter Block
                if let block {
                    for t in block.tracks {
                        guard let col = slots.firstIndex(of: .lane(t)) else { continue }
                        let top = block.rows.lowerBound
                        let bottom = min(block.rows.upperBound, lengths[t] - 1)
                        guard bottom >= top else { continue }
                        let rect = CGRect(x: x(col), y: M.rowY(top), width: M.columnWidth,
                                          height: M.rowY(bottom + 1) - M.rowY(top))
                        ctx.fill(Path(rect), with: .color(Theme.accent.opacity(0.22)))
                        ctx.stroke(Path(rect), with: .color(Theme.accent.opacity(0.8)), lineWidth: 1)
                    }
                }

                // Cursor
                let rowRect = CGRect(x: x(cursorCol), y: M.rowY(cursorRow),
                                     width: M.columnWidth, height: M.rowHeight)
                ctx.stroke(Path(rowRect), with: .color(Theme.accent.opacity(0.35)), lineWidth: 1)
                let fieldRect = CGRect(x: fieldX(cursorCol, field) - 1, y: M.rowY(cursorRow) + 1,
                                       width: CGFloat(field.width) * M.charWidth + 2, height: M.rowHeight - 2)
                ctx.fill(Path(roundedRect: fieldRect, cornerRadius: 2), with: .color(Theme.accent.opacity(0.35)))
                ctx.stroke(Path(roundedRect: fieldRect, cornerRadius: 2), with: .color(Theme.accent), lineWidth: 1)
            }
        }
        .frame(width: M.totalWidth(columns: session.trackerSlots.count), height: M.totalHeight)
        .allowsHitTesting(false)
    }
}

// MARK: - Spurköpfe

private struct TrackHeaderView: View {
    @Environment(Session.self) private var session
    @Binding var drag: RowDrag?
    private var rowDrag: RowDrag? { drag }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {  // links bündig – sonst wird das Gruppenband zentriert
            if !session.visibleGroups.isEmpty { TrackerGroupBand(drag: $drag) }
            headers
        }
        .coordinateSpace(name: "trackerHeaders")
    }

    /// Spalten, die sich umstellen lassen
    private var reorderRows: [Session.SongRow] { session.trackerSlots }

    /// Gruppe einer Spalte – beim Ziehen schon die am neuen Platz
    private func previewGroup(_ t: Int) -> TrackGroup? {
        if let d = rowDrag, d.item == .lane(t), let j = d.joinGroup { return session.group(id: j) }
        if let d = rowDrag, d.item == .lane(t) {
            return session.reorderGroup(track: t, in: d.preview).flatMap { session.group(id: $0) }
        }
        return session.group(of: t)
    }

    private var headers: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: M.rowNumberWidth, height: 1)
            ForEach(session.trackerSlots, id: \.self) { slot in
                switch slot {
                case .lane(let t): laneHeader(t)
                case .group(let id): if let g = session.group(id: id) { groupHeader(g) }
                }
            }
            Color.clear.frame(minWidth: 40, maxWidth: .infinity, maxHeight: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.panel)
    }

    /// Zugeklappte Gruppe: eine Spalte (der Name steht darüber im Gruppenband) – M/S und Mitglieder
    private func groupHeader(_ g: TrackGroup) -> some View {
        let members = session.members(of: g.id)
        return VStack(alignment: .leading, spacing: 3) {
            Text(members.map { session.voices[$0].name }.joined(separator: " · "))
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
            HStack(spacing: 4) {
                GroupMuteSolo(group: g)
                Text("\(members.count) Spuren").font(Theme.monoSmall).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 5)
        .frame(width: M.columnWidth, alignment: .leading)
        .background(g.swiftColor.opacity(Theme.groupHeaderTint))
        .overlay(alignment: .top) { Rectangle().fill(g.swiftColor).frame(height: 2) }
        .background(Theme.panel)
        .contentShape(Rectangle())
        .contextMenu { GroupContextMenu(group: g, rename: nil) }
        .help("Zugeklappte Gruppe „\(g.name)“ – ▸ im Band oder Doppelklick in die Spalte klappt sie auf. Ziehen verschiebt die ganze Gruppe")
        .frame(width: M.trackWidth, alignment: .leading)
        .liveReorder(.group(g.id), rows: { reorderRows }, vertical: false, unit: M.trackWidth,
                     space: "trackerHeaders", drag: $drag)
    }

    /// Spur hoch ins Gruppenband gezogen → in die Gruppe darunter
    private func joinTarget(_ p: CGPoint) -> UUID? {
        guard p.y < TrackerGroupBand.height + 4 else { return nil }
        let slots = session.trackerSlots
        guard let i = M.slotIndex(atX: p.x, count: slots.count) else { return nil }
        switch slots[i] {
        case .group(let id): return id
        case .lane(let l): return session.group(of: l)?.id
        }
    }

    private func laneHeader(_ t: Int) -> some View {
        Group {
                let voice = session.voices[t]
                let selected = t == session.cursorTrack
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 2) {
                        Text(voice.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selected ? Theme.accent : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        PatternSwitcher(track: t)
                    }
                    HStack(spacing: 4) {
                        HeaderToggle(label: "M", on: voice.muted, color: .red) {
                            session.setMuted(track: t, !voice.muted)
                        }
                        HeaderToggle(label: "S", on: voice.solo, color: .yellow) {
                            session.setSolo(track: t, !voice.solo)
                        }
                        Text("\(session.patterns[t].length)")
                            .font(Theme.monoSmall)
                            .foregroundStyle(.secondary)
                            .help("Spurlänge in 16teln")
                        if voice.generator == .slicer {
                            Image(systemName: "waveform").font(.system(size: 9)).foregroundStyle(Theme.accent)
                                .help("Slicer")
                        }
                        if voice.generator == .bass {
                            Image(systemName: "pianokeys").font(.system(size: 9)).foregroundStyle(Theme.pitch)
                                .help("Bass-Synth – Noten in der Tonhöhen-Spalte tippen")
                        }
                        if voice.generator == .poly {
                            Image(systemName: "music.quarternote.3").font(.system(size: 9)).foregroundStyle(Theme.pitch)
                                .help("Poly-Synth – eine Note spielt einen ganzen Akkord")
                        }
                        if voice.generator == .brass {
                            Image(systemName: "horn.blast").font(.system(size: 9)).foregroundStyle(Theme.brass)
                                .help("Blech – je lauter die Note, desto heller")
                        }
                        if voice.generator == .speech {
                            Image(systemName: "quote.bubble").font(.system(size: 9)).foregroundStyle(Theme.speech)
                                .help("Sprache – jede Note spricht den Text oder ein Wort")
                        }
                        if voice.evolve > 0 {
                            Image(systemName: "leaf.fill").font(.system(size: 9)).foregroundStyle(.green)
                                .help("Evolve aktiv")
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 5)
                .frame(width: M.columnWidth, alignment: .leading)
                .background(selected ? Theme.accent.opacity(0.08) : Color.clear)
                .contentShape(Rectangle())
                .onTapGesture { session.setCursor(track: t) }
                .overlay(alignment: .top) {
                    // Maschinenfarbe (Generator = blau); Gruppenmitglieder zeigen darüber ihre Gruppe
                    Rectangle().fill(previewGroup(t)?.swiftColor ?? Theme.generator.opacity(0.8)).frame(height: 2)
                }
                .background(Theme.panel)
                .contextMenu { TrackGroupMenu(track: t) }
                .help("Ziehen stellt die Spur um – hoch ins Gruppenband oder zwischen Mitglieder = in die Gruppe. Rechtsklick: Gruppen")
                .frame(width: M.trackWidth, alignment: .leading)
                .liveReorder(.lane(t), rows: { reorderRows }, vertical: false, unit: M.trackWidth,
                             space: "trackerHeaders", drag: $drag, join: joinTarget)
        }
    }
}

/// Band über den Spurköpfen: jede Gruppe schwebt über ihren Spalten – aufgeklappt über allen Mitgliedern,
/// zugeklappt über ihrer einen Spalte. Eine Spur hier hinein gezogen landet in der Gruppe.
private struct TrackerGroupBand: View {
    @Environment(Session.self) private var session
    @Binding var drag: RowDrag?
    static let height: CGFloat = 25

    private struct Segment: Identifiable {
        let id: Int  // erster Platz
        let group: TrackGroup?
        let columns: Int
    }

    private var segments: [Segment] {
        var out: [Segment] = []
        for (i, slot) in session.trackerSlots.enumerated() {
            let g: TrackGroup? = switch slot {
            case .group(let id): session.group(id: id)
            case .lane(let l): session.group(of: l)
            }
            if let last = out.last, let lg = last.group, lg.id == g?.id {
                out[out.count - 1] = Segment(id: last.id, group: lg, columns: last.columns + 1)
            } else {
                out.append(Segment(id: i, group: g, columns: 1))
            }
        }
        return out
    }

    var body: some View {
        // feste Positionen an den Spaltenkanten (Versatz statt Aneinanderreihen: nichts kann verrutschen)
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: M.totalWidth(columns: session.trackerSlots.count) + 40, height: 22)
            ForEach(segments) { seg in
                if let g = seg.group {
                    bar(g, target: drag?.joinGroup == g.id)
                        .frame(width: CGFloat(seg.columns) * M.trackWidth - 2, height: 22)
                        .offset(x: M.trackX(seg.id))
                        .liveReorder(.group(g.id), rows: { session.trackerSlots }, vertical: false,
                                     unit: M.trackWidth, space: "trackerHeaders", drag: $drag)
                }
            }
        }
        .frame(height: 22)
        .padding(.top, 3)
        .frame(maxWidth: .infinity, alignment: .leading)  // Hintergrund bis zum rechten Rand
        .background(Theme.panel)
    }

    private func bar(_ g: TrackGroup, target: Bool) -> some View {
        GroupTitle(group: g, compact: true)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.18)) { session.setGroupCollapsed(g.id, !g.collapsed) }
            }
            .background(RoundedRectangle(cornerRadius: 4).fill(g.swiftColor.opacity(target ? 0.45 : 0.2)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(target ? Color.white : g.swiftColor.opacity(0.7),
                                                              lineWidth: target ? 2 : 1))
            .help("Gruppe „\(g.name)“ – ziehen verschiebt die ganze Gruppe. Doppelklick auf den Namen: umbenennen. Rechtsklick: Farbe, auflösen")
    }
}

/// ◂ 01 ▸ – wählt das Pattern der Spur; ▸ am Ende legt ein neues an.
private struct PatternSwitcher: View {
    @Environment(Session.self) private var session
    let track: Int

    var body: some View {
        let index = session.editPatterns[track]
        let count = session.banks[track].count
        let playing = session.isPlaying && session.live.playingPatterns[track] == index
        HStack(spacing: 0) {
            Button { session.selectPattern(track: track, index - 1) } label: {
                Image(systemName: "chevron.left").font(.system(size: 8, weight: .bold)).frame(width: 12, height: 14)
            }
            .disabled(index == 0)
            Text(index.patternName)
                .font(Theme.monoSmall)
                .foregroundStyle(playing ? Theme.accent : .primary)
                .frame(width: 18)
            Button { session.selectPattern(track: track, index + 1) } label: {
                Image(systemName: index + 1 < count ? "chevron.right" : "plus").font(.system(size: 8, weight: .bold))
                    .frame(width: 12, height: 14)
            }
            .disabled(index + 1 >= maxPatterns)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Pattern \(index.patternName) von \(count) – ◂ ▸ wechseln, + legt ein neues an (Rechtsklick: mehr)")
        .contextMenu {
            Button("Neues leeres Pattern") { session.newPattern(track: track) }
            Button("Pattern duplizieren") { session.duplicatePattern(track: track) }
            Divider()
            Button("Pattern löschen", role: .destructive) { session.deletePattern(track: track) }
                .disabled(count <= 1)
        }
    }
}

private struct HeaderToggle: View {
    let label: String
    let on: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 15, height: 13)
                .background(on ? color.opacity(0.8) : Color.white.opacity(0.08))
                .foregroundStyle(on ? Color.black : Color.secondary)
                .clipShape(RoundedRectangle(cornerRadius: 2))
        }
        .buttonStyle(.plain)
        .help(label == "M" ? "Stumm" : "Solo")
    }
}

/// ⌨︎-Knopf: alle Tastenkürzel des Pattern-Editors
private struct ShortcutHelp: View {
    @State private var shown = false
    private let rows: [(String, String)] = [
        ("↑ ↓ ← →", "Cursor bewegen · Tab / ⇧Tab nächste Spur"),
        ("⇧ + Pfeile, ⇧-Klick, Ziehen", "Block markieren (über Zeilen und Spuren)"),
        ("⌘A", "ganze Spur markieren, nochmal: alle Spuren"),
        ("⌘C  ⌘X  ⌘V", "Block kopieren · ausschneiden · am Cursor einfügen"),
        ("⌥ + Pfeile", "Block verschieben"),
        ("⌘D", "Block darunter wiederholen"),
        ("⌘↑ ⌘↓  (⇧ Oktave)", "Block transponieren"),
        ("⌘I", "Lautstärke im Block verlaufen lassen"),
        ("⌫ / Entf", "Block bzw. Zeile leeren"),
        ("Esc", "Markierung aufheben"),
        ("↩  ·  .  ·  −", "Trigger · Feld löschen · Vorzeichen"),
        ("< >  ·  * /", "Schrittweite · Oktave"),
        ("⌘Z  ⇧⌘Z", "Rückgängig · Wiederholen"),
    ]

    var body: some View {
        Button { shown.toggle() } label: { Label("Kürzel", systemImage: "keyboard") }
            .buttonStyle(.borderless)
            .help("Alle Tastenkürzel des Pattern-Editors")
            .popover(isPresented: $shown) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach(rows, id: \.0) { key, text in
                        GridRow {
                            Text(key).font(Theme.mono).foregroundStyle(Theme.accent)
                            Text(text)
                        }
                    }
                }
                .font(.system(size: 12))
                .padding(14)
            }
    }
}

private struct StatusLine: View {
    let field: TrackerField
    let editStep: Int
    let octave: Int
    let melodic: Bool
    let focused: Bool

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(field.color).frame(width: 7, height: 7)
            Text(field.name)
            Text("Schritt \(editStep)  (< >)")
            Text("Oktave \(octave)  (* /)")
            Spacer()
            ShortcutHelp()
            Text(!focused ? "Klick ins Raster, um zu bearbeiten"
                 : field == .pitch || melodic
                 ? "Noten: Y/Z S X D C V G B H N J M · Q 2 W 3 E R 5 T 6 Z/Y 7 U · . löschen · Tab Spur"
                 : "↩ Trigger · Ziffern/Hex eingeben · − Vorzeichen · . löschen · Tab Spur · Leertaste Play")
                .lineLimit(1)
                .truncationMode(.head)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.panel)
    }
}
