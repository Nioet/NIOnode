import MusikEngine
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Maße des Arrangements: Spuren als Zeilen, Zeit nach rechts – wie in Logic.
enum ArrangeMetrics {
    static let headerWidth: CGFloat = 168
    static let rulerHeight: CGFloat = 34
    static let tempoHeight: CGFloat = 24
    static let cycleHeight: CGFloat = 14
    static let laneHeight: CGFloat = 60
    static let regionHeader: CGFloat = 15
    static let defaultRegionBars = 4
    static let barWidthRange: ClosedRange<Double> = 8...120

    /// Sichtbare Takte: immer etwas Platz hinter dem letzten Block
    static func bars(for song: Song) -> Int {
        min(maxBars, max(64, song.lastBar + 16, song.loopEnd + 8))
    }
}

private typealias M = ArrangeMetrics

/// Arrangement-Spuren: 0...7 Instrumente, ab 8 Effekt-Maschinen (siehe `effectLane`)
extension Session {
    func laneName(_ lane: Int) -> String {
        if let slot = effectSlot(lane: lane) { return graph.effect(slot)?.name ?? "Effekt" }
        return voices[lane].name
    }

    func laneColor(_ lane: Int) -> Color {
        effectSlot(lane: lane) == nil ? Theme.generator : Theme.effect
    }

    /// Dunkle Fläche der Regionen (wie die Maschinen-Kästen)
    func laneFill(_ lane: Int) -> Color {
        effectSlot(lane: lane) == nil ? Theme.generatorFill : Theme.effectFill
    }

    /// Inhalt eines Patterns: Noten (Instrument) oder gesetzte Schritte (Effekt)
    func laneContent(_ lane: Int, pattern: Int) -> String {
        if let slot = effectSlot(lane: lane) {
            guard let p = graph.effect(slot)?.patterns[safe: pattern] else { return "" }
            let steps = (0..<EffectPattern.paramCount).reduce(0) { n, k in
                n + (0..<p.length).filter { p[k, $0] != nil }.count
            }
            return "\(steps) Schritte"
        }
        return "\(noteCount(track: lane, pattern: pattern)) Noten"
    }

    /// Pattern zum Zeichnen wählen (Instrument: im Tracker, Effekt: im Effekt-Editor)
    func selectLanePattern(_ lane: Int, _ pattern: Int) {
        if let slot = effectSlot(lane: lane) {
            selectEffectPattern(slot: slot, pattern)
        } else {
            selectPattern(track: lane, pattern)
            setCursor(track: lane)
        }
    }

    /// Pattern bearbeiten: Tracker bzw. Maschinen-Ansicht mit dem Effekt-Editor
    func openLanePattern(_ lane: Int, _ pattern: Int) {
        if let slot = effectSlot(lane: lane) {
            openEffectPattern(slot: slot, pattern)
        } else {
            selectLanePattern(lane, pattern)
            patternArea = .tracks
            workspace = .pattern
        }
    }
}

/// Nutzlast beim Ziehen eines Patterns aus der Palette
private enum PatternDrag {
    static let prefix = "musikapp.pattern:"

    static func payload(track: Int, pattern: Int?) -> String { "\(prefix)\(track):\(pattern ?? -1)" }

    static func parse(_ s: String) -> (track: Int, pattern: Int?)? {
        guard s.hasPrefix(prefix) else { return nil }
        let parts = s.dropFirst(prefix.count).split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<songLaneCount).contains(parts[0]) else { return nil }
        return (parts[0], parts[1] >= 0 ? parts[1] : nil)
    }
}

// MARK: - Arrangement

/// Grafischer Song-Editor: Regionen ziehen, verlängern, kopieren, neu zeichnen.
struct SongView: View {
    @Environment(Session.self) private var session
    @AppStorage("arrangeBarWidth") private var barWidth: Double = 28
    @FocusState private var focused: Bool
    @State private var deleteMonitor: Any?
    @State private var rowDrag: RowDrag?

    /// Zeilen, die sich umstellen lassen (Spuren und Gruppenköpfe; Effekt-Spuren bleiben unten)
    private var reorderRows: [Session.SongRow] {
        session.songRows.filter { $0.lane.map { effectSlot(lane: $0) == nil } ?? true }
    }

    /// Beim Ziehen einer Spur: in welcher Gruppe sie landen würde (Einrückung schon in der Vorschau)
    private func previewGroup(_ lane: Int) -> TrackGroup?? {
        guard let d = rowDrag, d.item == .lane(lane) else { return nil }
        return .some(session.reorderGroup(track: lane, in: d.preview).flatMap { session.group(id: $0) })
    }

    var body: some View {
        let bars = M.bars(for: session.song)
        let bw = CGFloat(barWidth)
        VStack(spacing: 0) {
            ArrangeToolbar(barWidth: $barWidth)
            Divider()
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Text("Spuren")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                            .padding(.leading, 10)
                            .padding(.bottom, 5)
                            .frame(height: M.rulerHeight)
                            .background(Theme.panel)
                        HStack(spacing: 5) {
                            Image(systemName: "metronome").font(.system(size: 10))
                            Text("Tempo").font(.system(size: 11, weight: .semibold))
                            Spacer()
                            Text("\(Int(session.bpm.rounded()))").font(Theme.monoSmall).foregroundStyle(.secondary)
                                .help("Grundtempo (oben in der Leiste) – gilt bis zum ersten Tempowechsel")
                        }
                        .padding(.horizontal, 10)
                        .frame(height: M.tempoHeight)
                        .background(Theme.panel)
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1) }
                        .help("Tempo-Spur: Doppelklick legt einen Tempowechsel an, hoch/runter ziehen ändert ihn, seitwärts verschiebt, Rechtsklick löscht")
                        ForEach(session.songRows, id: \.self) { row in
                            switch row {
                            case .group(let id):
                                if let g = session.group(id: id) {
                                    GroupLaneHeader(group: g)
                                        .liveReorder(row, rows: { reorderRows }, vertical: true, unit: M.laneHeight,
                                                     space: "songHeaders", drag: $rowDrag)
                                }
                            case .lane(let lane):
                                if let slot = effectSlot(lane: lane) {
                                    EffectLaneHeader(slot: slot)
                                } else {
                                    TrackHeader(track: lane, previewGroup: previewGroup(lane))
                                        .liveReorder(row, rows: { reorderRows }, vertical: true, unit: M.laneHeight,
                                                     space: "songHeaders", drag: $rowDrag)
                                }
                            }
                        }
                    }
                    .coordinateSpace(name: "songHeaders")
                    .frame(width: M.headerWidth)
                    Rectangle().fill(Color.black.opacity(0.5)).frame(width: 1)
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            Ruler(bars: bars, barWidth: bw)
                            TempoLane(bars: bars, barWidth: bw)
                            Lanes(bars: bars, barWidth: bw, zoom: $barWidth, rowDrag: rowDrag) { focused = true }
                        }
                    }
                }
            }
            ArrangeStatusLine()
        }
        .background(Theme.background)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat], action: handleKey)
        .onAppear {
            focused = true
            installDeleteMonitor()
        }
        .onDisappear { removeDeleteMonitor() }
    }

    /// ⌫ löscht die ausgewählte Region – auch wenn der Fokus gerade im Inspector liegt
    /// (aber nicht, während in ein Textfeld getippt wird).
    private func installDeleteMonitor() {
        #if os(macOS)
        guard deleteMonitor == nil else { return }
        let session = session
        deleteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 51 || event.keyCode == 117,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  session.workspace == .song, let sel = session.songSelection,
                  !(event.window?.firstResponder is NSText) else { return event }
            session.deleteRegion(track: sel.track, id: sel.id)
            return nil
        }
        #endif
    }

    private func removeDeleteMonitor() {
        #if os(macOS)
        if let m = deleteMonitor { NSEvent.removeMonitor(m) }
        deleteMonitor = nil
        #endif
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let sel = session.songSelection
        let region = sel.flatMap { session.song.region(track: $0.track, id: $0.id) }
        if press.modifiers.contains(.command) {
            if press.characters.lowercased() == "d", let sel {
                session.duplicateRegion(track: sel.track, id: sel.id)
                return .handled
            }
            return .ignored
        }
        switch press.key {
        case .space:
            if session.isPlaying {
                session.setPlaying(false)
            } else {
                session.setPlayMode(.song)
                session.setPlaying(true)
            }
            return .handled
        case .delete, .deleteForward:
            if !session.markedLanes.isEmpty {
                session.deleteMarkedLanes()
                return .handled
            }
            guard let sel else { return .ignored }
            session.deleteRegion(track: sel.track, id: sel.id)
            return .handled
        case .leftArrow, .rightArrow:
            guard let sel, let region else { return .ignored }
            let d = press.key == .leftArrow ? -1 : 1
            if press.modifiers.contains(.shift) {
                session.resizeRegion(track: sel.track, id: sel.id, length: max(1, region.length + d))
            } else {
                session.moveRegion(track: sel.track, id: sel.id, toTrack: sel.track,
                                   bar: (region.bar + d).clamped(to: 0...(maxBars - region.length)))
            }
            return .handled
        case .return:
            guard let sel else { return .ignored }
            session.openRegion(track: sel.track, id: sel.id)
            return .handled
        case .escape:
            session.selectRegion(nil)
            return .handled
        default:
            return .ignored
        }
    }
}

// MARK: - Werkzeugleiste

private struct ArrangeToolbar: View {
    @Environment(Session.self) private var session
    @Binding var barWidth: Double

    var body: some View {
        HStack(spacing: 10) {
            Text("Arrangement").font(.system(size: 12, weight: .semibold))
            if session.playMode != .song {
                Button {
                    session.setPlayMode(.song)
                } label: {
                    Label("Loop-Modus aktiv – auf Song umschalten", systemImage: "exclamationmark.circle")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(Theme.accent)
                .help("Im Loop-Modus wiederholt jede Spur nur ihr Pattern; das Arrangement spielt im Song-Modus.")
            }
            Spacer()
            Button {
                let lane = session.songSelection?.track ?? session.cursorTrack
                session.addRegion(track: lane, bar: session.songPosition, length: M.defaultRegionBars)
            } label: {
                Label("Region", systemImage: "plus.rectangle")
            }
            .controlSize(.small)
            .help("Neue Region auf der gewählten Spur an der Startposition (Pattern aus dem Tracker)")
            HStack(spacing: 4) {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
                Slider(value: $barWidth, in: M.barWidthRange).frame(width: 110).controlSize(.small)
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
            }
            .help("Zoom (auch per Pinch auf dem Trackpad)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.panel)
    }
}

// MARK: - Spurköpfe

private struct TrackHeader: View {
    @Environment(Session.self) private var session
    let track: Int
    /// Beim Ziehen: Gruppe am neuen Platz (nil = wie jetzt)
    var previewGroup: TrackGroup?? = nil

    var body: some View {
        let voice = session.voices[track]
        let selected = session.cursorTrack == track || session.markedLanes.contains(track)
        let group = previewGroup ?? session.group(of: track)
        HStack(spacing: 8) {
            // ohne Gruppe: Streifen in Maschinenfarbe; in einer Gruppe zeigt die durchgehende Gruppenlinie die Zugehörigkeit
            if group == nil { RoundedRectangle(cornerRadius: 2).fill(Theme.generator).frame(width: 3) }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: voice.generator.symbol)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(voice.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(session.isAudible(track) ? .primary : .secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    HeaderToggle(label: "M", on: voice.muted, color: .orange, help: "Stumm") {
                        session.setMuted(track: track, !voice.muted)
                    }
                    HeaderToggle(label: "S", on: voice.solo, color: .yellow, help: "Solo") {
                        session.setSolo(track: track, !voice.solo)
                    }
                    Spacer(minLength: 0)
                    Text("\(session.banks[track].count) P")
                        .font(Theme.monoSmall)
                        .foregroundStyle(.secondary)
                        .help("Patterns in der Bank dieser Spur")
                }
            }
        }
        .padding(.leading, group == nil ? 8 : 22)  // Einrückung unter dem Gruppenkopf
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .frame(height: M.laneHeight)
        .background(selected ? Theme.accent.opacity(0.1) : Color.clear)
        .background(group.map { $0.swiftColor.opacity(Theme.groupTint) } ?? Color.clear)
        .background(Theme.column)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1) }
        .overlay(alignment: .leading) {
            // eine Linie über die ganze Gruppe: Kopf und alle Mitglieder (liegt über den Trennstrichen)
            if let group { Rectangle().fill(group.swiftColor).frame(width: 4) }
        }
        .contentShape(Rectangle())
        .onTapGesture { mark() }
        .contextMenu {
            TrackGroupMenu(track: track)
            Divider()
            if session.markedLanes.count > 1 && session.markedLanes.contains(track) {
                Button("\(session.markedLanes.count) markierte Spuren löschen", role: .destructive) {
                    session.deleteMarkedLanes()
                }
            } else {
                Button("Spur löschen", role: .destructive) { session.removeGenerator(track: track) }
            }
        }
        .help("Ziehen stellt die Spur um – unter einen Gruppenkopf oder zwischen Mitglieder = in die Gruppe. ⌘-/⇧-Klick markiert mehrere Spuren: dann verlängert das Ziehen an einer Regionskante alle, Rückschritt-Taste löscht sie. Rechtsklick: Gruppen")
    }
}

extension TrackHeader {
    /// Klick wählt die Spur; ⌘-Klick nimmt sie zur Markierung dazu/heraus, ⇧-Klick markiert den Bereich bis hier
    fileprivate func mark() {
        #if os(macOS)
        let flags = NSEvent.modifierFlags
        let lanes = session.songRows.compactMap(\.lane).filter { effectSlot(lane: $0) == nil }
        if flags.contains(.shift), let a = lanes.firstIndex(of: session.cursorTrack), let b = lanes.firstIndex(of: track) {
            session.markedLanes = Set(lanes[min(a, b)...max(a, b)])
            return
        }
        if flags.contains(.command) {
            var marked = session.markedLanes
            if marked.isEmpty { marked.insert(session.cursorTrack) }
            if marked.contains(track) && marked.count > 1 { marked.remove(track) } else { marked.insert(track) }
            session.markedLanes = marked
            if !marked.contains(session.cursorTrack), let first = marked.first { session.setCursor(track: first) }
            return
        }
        #endif
        session.markedLanes = []
        session.setCursor(track: track)
    }
}

/// Kopf einer Gruppe im Arrangement: darunter (aufgeklappt) ihre Spuren
private struct GroupLaneHeader: View {
    @Environment(Session.self) private var session
    let group: TrackGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GroupTitle(group: group)
            Text(group.collapsed ? "zugeklappt – Klick öffnet" : "Spur unter den Kopf ziehen = hinein")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .padding(.leading, 23)
        }
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: M.laneHeight)
        .background(group.swiftColor.opacity(Theme.groupHeaderTint))
        .background(Theme.column)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1) }
        .overlay(alignment: .leading) { Rectangle().fill(group.swiftColor).frame(width: 4) }
        .contentShape(Rectangle())
        .onTapGesture {  // Klick auf die farbige Fläche klappt auf/zu
            withAnimation(.easeInOut(duration: 0.18)) { session.setGroupCollapsed(group.id, !group.collapsed) }
        }
        .help("Gruppe – ziehen verschiebt die ganze Gruppe. Doppelklick auf den Namen: umbenennen. Rechtsklick: Farbe, auflösen")
    }
}

/// Kopf einer Effekt-Spur: Name der Maschine, Anzahl Effekt-Patterns
private struct EffectLaneHeader: View {
    @Environment(Session.self) private var session
    let slot: Int

    var body: some View {
        let machine = session.graph.effect(slot)
        let selected = session.machineSelection == .node(.effect(slot))
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.effect).frame(width: 4)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(machine?.name ?? "Effekt")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text(machine?.kind.name ?? "")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("\(machine?.patterns.count ?? 0) P")
                        .font(Theme.monoSmall)
                        .foregroundStyle(.secondary)
                        .help("Effekt-Patterns dieser Maschine")
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(height: M.laneHeight)
        .background(selected ? Theme.accent.opacity(0.1) : Theme.effect.opacity(0.06))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { session.select(.node(.effect(slot))) }
        .onTapGesture(count: 2) { session.openEffectPattern(slot: slot) }
        .help("Effekt-Spur: Regionen spielen Effekt-Patterns. Regionen lassen sich zu Maschinen derselben Art ziehen. Doppelklick öffnet das Effekt-Pattern.")
    }
}

private struct HeaderToggle: View {
    let label: String
    let on: Bool
    let color: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 16, height: 14)
                .foregroundStyle(on ? Color.black : Color.secondary)
                .background(on ? color : Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

extension Generator {
    var symbol: String {
        switch self {
        case .fm: "waveform"
        case .slicer: "scissors"
        case .bass: "pianokeys"
        case .poly: "music.quarternote.3"
        case .speech: "quote.bubble"
        case .brass: "horn.blast"
        case .wave: "waveform.path"
        case .phys: "guitars"
        case .grain: "circle.dotted"
        case .sampler: "pianokeys.inverse"
        case .drone: "wind"
        case .chip: "gamecontroller"
        case .strings: "tuningfork"
        case .robo: "cpu"
        }
    }
}

// MARK: - Lineal mit Loop-Bereich und Startposition

private struct LoopRange: Equatable {
    var start: Int
    var end: Int
}

/// Tempo-Spur unter dem Lineal: Tempowechsel als Fähnchen, dazwischen eine Stufenlinie.
private struct TempoLane: View {
    @Environment(Session.self) private var session
    let bars: Int
    let barWidth: CGFloat

    @State private var drag: (bar: Int, startBpm: Float, axis: Int)?  // axis 0 = offen, 1 = Tempo, 2 = Takt

    var body: some View {
        let marks = session.song.tempo
        let values = [session.bpm] + marks.map(\.bpm)
        let lo = (values.min() ?? 120) - 10, hi = (values.max() ?? 120) + 10
        let y: (Float) -> CGFloat = { bpm in
            let u = CGFloat((bpm - lo) / max(1, hi - lo))
            return M.tempoHeight - 4 - u * (M.tempoHeight - 8)
        }
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.panel))
                for b in stride(from: 0, through: bars, by: 4) {
                    ctx.fill(Path(CGRect(x: CGFloat(b) * barWidth, y: 0, width: 1, height: size.height)),
                             with: .color(.white.opacity(0.06)))
                }
                // Stufenlinie: Grundtempo bis zum ersten Wechsel, dann je Wechsel
                var line = Path()
                var x0: CGFloat = 0, current = session.bpm
                line.move(to: CGPoint(x: 0, y: y(current)))
                for m in marks {
                    let x = CGFloat(m.bar) * barWidth
                    line.addLine(to: CGPoint(x: x, y: y(current)))
                    line.addLine(to: CGPoint(x: x, y: y(m.bpm)))
                    current = m.bpm
                    x0 = x
                }
                _ = x0
                line.addLine(to: CGPoint(x: size.width, y: y(current)))
                ctx.stroke(line, with: .color(Theme.cycle.opacity(0.7)), lineWidth: 1.5)
                ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)),
                         with: .color(.black.opacity(0.35)))
            }
            .allowsHitTesting(false)
            ForEach(marks, id: \.bar) { m in
                Text("\(Int(m.bpm.rounded()))")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 4)
                    .frame(height: 15)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Theme.cycle))
                    .offset(x: CGFloat(m.bar) * barWidth + 2, y: 4)
                    .gesture(markDrag(m))
                    .contextMenu {
                        Button("Tempowechsel löschen", role: .destructive) { session.removeTempoMark(bar: m.bar) }
                    }
                    .help("Takt \(m.bar + 1): \(Int(m.bpm.rounded())) BPM – hoch/runter ziehen ändert das Tempo, seitwärts verschiebt")
            }
        }
        .frame(width: CGFloat(bars) * barWidth, height: M.tempoHeight, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, coordinateSpace: .local) { p in
            let bar = Int(floor(p.x / barWidth)).clamped(to: 0...(maxBars - 1))
            session.setTempoMark(bar: bar, bpm: session.tempo(atBar: bar))
        }
    }

    private func markDrag(_ m: TempoMark) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                var d = drag ?? (m.bar, m.bpm, 0)
                if d.axis == 0 { d.axis = abs(v.translation.height) > abs(v.translation.width) ? 1 : 2 }
                if d.axis == 1 {
                    let bpm = (d.startBpm - Float(v.translation.height) / 2).rounded()
                    session.setTempoMark(bar: m.bar, bpm: bpm, undoable: drag == nil)
                }
                drag = d
            }
            .onEnded { v in
                if let d = drag, d.axis == 2 {
                    let to = (d.bar + Int((v.translation.width / barWidth).rounded())).clamped(to: 0...(maxBars - 1))
                    session.moveTempoMark(from: d.bar, to: to)
                }
                drag = nil
            }
    }
}

private struct Ruler: View {
    @Environment(Session.self) private var session
    let bars: Int
    let barWidth: CGFloat

    private enum Mode {
        case cycle(kind: CycleKind, original: LoopRange, anchor: Int)
        case position
    }

    private enum CycleKind { case start, end, move, new }

    @State private var mode: Mode?
    @State private var loopPreview: LoopRange?
    @State private var positionPreview: Int?

    var body: some View {
        let song = session.song
        let loop = loopPreview ?? LoopRange(start: song.loopStart, end: song.loopEnd)
        let songMode = session.playMode == .song
        let row = songMode ? session.live.songRow : -1
        let position = positionPreview ?? session.songPosition
        let bw = barWidth

        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.panel))
            ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: M.cycleHeight)),
                     with: .color(Color.black.opacity(0.25)))
            // Loop-Bereich (gelb wie der Cycle in Logic)
            let loopRect = CGRect(x: CGFloat(loop.start) * bw, y: 2,
                                  width: CGFloat(loop.end - loop.start) * bw, height: M.cycleHeight - 4)
            ctx.fill(Path(roundedRect: loopRect, cornerRadius: 3),
                     with: .color(Theme.cycle.opacity(songMode ? 0.85 : 0.35)))

            // Takte
            let step = bw >= 24 ? 1 : (bw >= 12 ? 2 : (bw >= 7 ? 4 : 8))
            for b in 0...bars {
                let x = CGFloat(b) * bw
                let major = b % step == 0
                ctx.fill(Path(CGRect(x: x, y: major ? M.cycleHeight : size.height - 6, width: 1,
                                     height: major ? size.height - M.cycleHeight : 6)),
                         with: .color(.white.opacity(major ? 0.22 : 0.1)))
                if major && b < bars {
                    ctx.draw(Text("\(b + 1)").font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.white.opacity(0.6)),
                             at: CGPoint(x: x + 3, y: M.cycleHeight + 2), anchor: .topLeading)
                }
            }
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)),
                     with: .color(Color.black.opacity(0.5)))

            // Abspielposition (Dreieck)
            let x = row >= 0 ? CGFloat(row) / CGFloat(rowsPerBar) * bw : CGFloat(position) * bw
            var tri = Path()
            tri.move(to: CGPoint(x: x - 5, y: M.cycleHeight))
            tri.addLine(to: CGPoint(x: x + 5, y: M.cycleHeight))
            tri.addLine(to: CGPoint(x: x, y: M.cycleHeight + 7))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(row >= 0 ? .white : .white.opacity(0.55)))
        }
        .frame(width: CGFloat(bars) * barWidth, height: M.rulerHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged(changed)
            .onEnded { _ in
                switch mode {
                case .cycle:
                    if let l = loopPreview { session.setLoop(start: l.start, end: l.end) }
                case .position:
                    if let p = positionPreview { session.setSongPosition(p) }
                case nil: break
                }
                mode = nil
                loopPreview = nil
                positionPreview = nil
            })
        .help("Oben (gelb): Loop-Bereich ziehen oder Ränder verschieben · Unten: Startposition setzen")
    }

    private func changed(_ v: DragGesture.Value) {
        let bw = barWidth
        if mode == nil {
            if v.startLocation.y < M.cycleHeight + 2 {
                let song = session.song
                let original = LoopRange(start: song.loopStart, end: song.loopEnd)
                let sx = v.startLocation.x
                let x0 = CGFloat(original.start) * bw, x1 = CGFloat(original.end) * bw
                let kind: CycleKind
                if abs(sx - x0) < 6 { kind = .start }
                else if abs(sx - x1) < 6 { kind = .end }
                else if sx > x0 && sx < x1 { kind = .move }
                else { kind = .new }
                mode = .cycle(kind: kind, original: original, anchor: max(0, Int(floor(sx / bw))))
            } else {
                mode = .position
            }
        }
        switch mode {
        case .cycle(let kind, let o, let anchor):
            let snapped = Int((v.location.x / bw).rounded())
            switch kind {
            case .start:
                loopPreview = LoopRange(start: snapped.clamped(to: 0...(o.end - 1)), end: o.end)
            case .end:
                loopPreview = LoopRange(start: o.start, end: snapped.clamped(to: (o.start + 1)...maxBars))
            case .move:
                let len = o.end - o.start
                let s = (o.start + Int((v.translation.width / bw).rounded())).clamped(to: 0...(maxBars - len))
                loopPreview = LoopRange(start: s, end: s + len)
            case .new:
                let b = Int(floor(v.location.x / bw)).clamped(to: 0...(maxBars - 1))
                loopPreview = LoopRange(start: min(anchor, b), end: max(anchor, b) + 1)
            }
        case .position:
            positionPreview = Int(floor(v.location.x / bw)).clamped(to: 0...(maxBars - 1))
        case nil:
            break
        }
    }
}

// MARK: - Spuren mit Regionen

/// Was gerade gezogen wird (die Änderung wird erst beim Loslassen übernommen = ein Undo-Schritt).
private struct RegionDrag: Equatable {
    enum Kind { case move, resize, draw }
    var kind: Kind
    var sourceTrack: Int
    var region: SongRegion
    var track: Int
    var bar: Int
    var length: Int
    var copy = false
    /// Beim Verlängern: weitere Regionen (markierte Spuren, Gruppenmitglieder), die um gleich viel mitwachsen
    var extras: [SongSelection] = []

    var preview: SongRegion { SongRegion(id: region.id, bar: bar, length: length, pattern: region.pattern) }
    var delta: Int { length - region.length }

    /// Länge einer mitgezogenen Region in der Vorschau
    func previewLength(_ r: SongRegion, track: Int) -> Int? {
        guard kind == .resize, extras.contains(SongSelection(track: track, id: r.id)) else { return nil }
        return (r.length + delta).clamped(to: 1...(maxBars - r.bar))
    }
}

/// Mausposition für Kontextmenü und Zeiger, ohne neu zu zeichnen
private final class HoverBox {
    var point: CGPoint?
}

private struct Lanes: View {
    @Environment(Session.self) private var session
    let bars: Int
    let barWidth: CGFloat
    @Binding var zoom: Double
    let rowDrag: RowDrag?
    let focus: () -> Void

    @State private var drag: RegionDrag?
    @State private var hover = HoverBox()
    @State private var zoomStart: Double?

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Je Zeile eine eigene Bahn: beim Umstellen einer Spur wandert ihr ganzer Inhalt mit
            let loop = LoopRange(start: session.song.loopStart, end: session.song.loopEnd)
            ForEach(Array(session.songRows.enumerated()), id: \.element) { i, row in
                let shift = rowDrag?.shift(row, unit: M.laneHeight, in: session) ?? 0
                let lifted = rowDrag?.carries(row, in: session) == true
                LaneRow(row: row, index: i, bars: bars, barWidth: barWidth, loop: loop, drag: drag)
                    .frame(width: CGFloat(bars) * barWidth, height: M.laneHeight)
                    .shadow(color: .black.opacity(lifted ? 0.6 : 0), radius: lifted ? 8 : 0, y: lifted ? 2 : 0)
                    .offset(y: CGFloat(i) * M.laneHeight + shift)
                    .zIndex(lifted ? 10 : 0)
                    .animation(lifted ? nil : .easeInOut(duration: 0.16), value: shift)
            }
            PlayheadLine(barWidth: barWidth)
        }
        .frame(width: CGFloat(bars) * barWidth, height: CGFloat(session.songRows.count) * M.laneHeight)
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
            focus()
            guard let h = hit(tap.location) else { session.selectRegion(nil); return }
            if let r = h.region {
                session.selectRegion(SongSelection(track: h.track, id: r.id))
            } else {
                session.selectRegion(nil)
                session.markedLanes = []
                selectLane(h.track)
            }
        })
        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
            guard let h = hit(tap.location) else {
                // Doppelklick auf eine Gruppenzeile klappt sie auf/zu
                if case .group(let id) = row(atY: tap.location.y), let g = session.group(id: id) {
                    withAnimation(.easeInOut(duration: 0.18)) { session.setGroupCollapsed(id, !g.collapsed) }
                }
                return
            }
            if let r = h.region {
                session.openRegion(track: h.track, id: r.id)
            } else {
                session.addRegion(track: h.track, bar: h.bar, length: M.defaultRegionBars)
            }
        })
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                let start = zoomStart ?? zoom
                zoomStart = start
                zoom = (start * v.magnification).clamped(to: M.barWidthRange)
            }
            .onEnded { _ in zoomStart = nil })
        .onContinuousHover { phase in
            switch phase {
            case .active(let p):
                hover.point = p
                #if os(macOS)
                guard drag == nil else { return }
                if groupEdge(p) != nil { NSCursor.resizeLeftRight.set(); return }
                guard let h = hit(p) else { return }
                (h.edge ? NSCursor.resizeLeftRight : (h.region != nil ? NSCursor.openHand : NSCursor.arrow)).set()
                #endif
            case .ended:
                #if os(macOS)
                NSCursor.arrow.set()
                #endif
            }
        }
        .contextMenu { contextMenu }
        .dropDestination(for: String.self) { items, location in
            drop(items, at: location)
        }
    }

    // MARK: Treffer

    private struct Hit {
        var track: Int
        var bar: Int
        var region: SongRegion?
        var edge: Bool
    }

    /// Zeile in dieser Höhe (Spur oder Gruppenkopf)
    private func row(atY y: CGFloat) -> Session.SongRow? {
        let rows = session.songRows
        guard !rows.isEmpty else { return nil }
        return rows[Int(y / M.laneHeight).clamped(to: 0...(rows.count - 1))]
    }

    /// Arrangement-Spur in dieser Höhe (nil = Gruppenkopf)
    private func lane(atY y: CGFloat) -> Int? { row(atY: y)?.lane }

    /// Farbe der Gruppenzeilen
    private var rowColors: [UUID: Color] {
        Dictionary(uniqueKeysWithValues: session.visibleGroups.map { ($0.id, $0.swiftColor) })
    }

    private func selectLane(_ lane: Int) {
        if let slot = effectSlot(lane: lane) {
            session.select(.node(.effect(slot)))
        } else {
            session.setCursor(track: lane)
        }
    }

    private func hit(_ p: CGPoint) -> Hit? {
        guard let track = lane(atY: p.y) else { return nil }
        let bar = Int(floor(p.x / barWidth)).clamped(to: 0...(maxBars - 1))
        let song = session.song
        // Rechte Kante: die letzten Pixel einer Region oder knapp dahinter
        let grab = min(8, barWidth / 3)
        if let r = song.tracks[track].first(where: { abs(p.x - CGFloat($0.end) * barWidth) <= grab }) {
            return Hit(track: track, bar: bar, region: r, edge: true)
        }
        return Hit(track: track, bar: bar, region: song.region(track: track, at: bar), edge: false)
    }

    /// Gruppenzeile: Kante bei einem Regionsende der Mitglieder → (Mitglied, Region, Ende)
    private func groupEdge(_ p: CGPoint) -> (track: Int, region: SongRegion, members: [Int])? {
        guard case .group(let id) = row(atY: p.y) else { return nil }
        let members = session.members(of: id)
        let grab = min(8, barWidth / 3)
        for t in members {
            if let r = session.song.tracks[t].first(where: { abs(p.x - CGFloat($0.end) * barWidth) <= grab }) {
                return (t, r, members)
            }
        }
        return nil
    }

    // MARK: Ziehen

    private var optionDown: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.option)
        #else
        false
        #endif
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                if drag == nil { begin(at: v.startLocation) }
                guard var d = drag else { return }
                switch d.kind {
                case .move:
                    let delta = Int((v.translation.width / barWidth).rounded())
                    d.bar = (d.region.bar + delta).clamped(to: 0...(maxBars - d.length))
                    // Instrument-Regionen wandern zwischen Instrumenten, Effekt-Regionen nur zu Maschinen derselben Art
                    if let target = lane(atY: v.location.y) {
                        d.track = session.canShareLanes(d.sourceTrack, target) ? target : d.sourceTrack
                    }
                    d.copy = optionDown
                    #if os(macOS)
                    (d.copy ? NSCursor.dragCopy : NSCursor.closedHand).set()
                    #endif
                case .resize:
                    let end = Int((v.location.x / barWidth).rounded())
                    d.length = (end - d.region.bar).clamped(to: 1...(maxBars - d.region.bar))
                case .draw:
                    let b = Int(floor(v.location.x / barWidth)).clamped(to: 0...(maxBars - 1))
                    d.bar = min(b, d.region.bar)
                    d.length = abs(b - d.region.bar) + 1
                }
                drag = d
            }
            .onEnded { _ in
                guard let d = drag else { return }
                drag = nil
                switch d.kind {
                case .move:
                    session.moveRegion(track: d.sourceTrack, id: d.region.id, toTrack: d.track, bar: d.bar, copy: d.copy)
                case .resize:
                    if d.extras.isEmpty {
                        session.resizeRegion(track: d.sourceTrack, id: d.region.id, length: d.length)
                    } else {
                        session.resizeRegions([SongSelection(track: d.sourceTrack, id: d.region.id)] + d.extras, by: d.delta)
                    }
                case .draw:
                    session.addRegion(track: d.track, bar: d.bar, length: d.length)
                }
                #if os(macOS)
                NSCursor.arrow.set()
                #endif
            }
    }

    private func begin(at p: CGPoint) {
        focus()
        // Gruppenzeile: Kante ziehen verlängert die Regionen aller Mitglieder, die dort enden
        if let g = groupEdge(p) {
            let others = session.extendTargets(lanes: g.members.filter { $0 != g.track }, end: g.region.end)
            drag = RegionDrag(kind: .resize, sourceTrack: g.track, region: g.region, track: g.track,
                              bar: g.region.bar, length: g.region.length, extras: others)
            return
        }
        guard let h = hit(p) else { return }
        if let r = h.region {
            session.selectRegion(SongSelection(track: h.track, id: r.id))
            // markierte Spuren wachsen mit
            let marked = session.markedLanes
            let extras = h.edge && marked.count > 1 && marked.contains(h.track)
                ? session.extendTargets(lanes: marked.filter { $0 != h.track }.sorted(), end: r.end) : []
            drag = RegionDrag(kind: h.edge ? .resize : .move, sourceTrack: h.track, region: r,
                              track: h.track, bar: r.bar, length: r.length, extras: extras)
        } else {
            session.selectRegion(nil)
            selectLane(h.track)
            let template = SongRegion(bar: h.bar, length: 1, pattern: session.editPattern(lane: h.track))
            drag = RegionDrag(kind: .draw, sourceTrack: h.track, region: template,
                              track: h.track, bar: h.bar, length: 1)
        }
    }

    // MARK: Kontextmenü und Drop

    /// Region unter der Maus, sonst die ausgewählte
    private func targetRegion() -> (track: Int, region: SongRegion)? {
        if let p = hover.point, let h = hit(p), let r = h.region { return (h.track, r) }
        if let sel = session.songSelection, let r = session.song.region(track: sel.track, id: sel.id) {
            return (sel.track, r)
        }
        return nil
    }

    @ViewBuilder private var contextMenu: some View {
        Button("Region hier anlegen") {
            guard let p = hover.point, let h = hit(p) else { return }
            session.addRegion(track: h.track, bar: h.bar, length: M.defaultRegionBars)
        }
        Divider()
        Button("Duplizieren (⌘D)") {
            if let t = targetRegion() { session.duplicateRegion(track: t.track, id: t.region.id) }
        }
        Button("Eigenes Pattern daraus") {
            if let t = targetRegion() { session.makeRegionUnique(track: t.track, id: t.region.id) }
        }
        Button("Pattern öffnen (↩)") {
            if let t = targetRegion() { session.openRegion(track: t.track, id: t.region.id) }
        }
        Divider()
        Button("Löschen (⌫)", role: .destructive) {
            if let t = targetRegion() { session.deleteRegion(track: t.track, id: t.region.id) }
        }
    }

    private func drop(_ items: [String], at location: CGPoint) -> Bool {
        guard let item = items.first, let payload = PatternDrag.parse(item), let h = hit(location) else { return false }
        let pattern: Int?
        // Effekt-Patterns nur zu Maschinen derselben Art (Delay → Delay 2)
        guard session.canShareLanes(payload.track, h.track) else { return false }
        if let index = payload.pattern, index < session.patternCount(lane: payload.track) {
            pattern = session.importLanePattern(from: payload.track, index, into: h.track)
        } else {
            pattern = session.appendEmptyPattern(track: h.track)
        }
        guard let pattern else { return false }
        focus()
        return session.addRegion(track: h.track, bar: h.bar, length: M.defaultRegionBars, pattern: pattern) != nil
    }
}

/// Eine Bahn: Hintergrund, Taktlinien, Loop-Tönung und ihre Regionen (Gruppenzeile: Übersicht der Mitglieder).
/// Lokal gezeichnet (Zeile 0), damit die ganze Bahn beim Umstellen mitwandern kann.
private struct LaneRow: View {
    @Environment(Session.self) private var session
    let row: Session.SongRow
    let index: Int
    let bars: Int
    let barWidth: CGFloat
    let loop: LoopRange
    let drag: RegionDrag?

    var body: some View {
        let song = session.song
        let selection = session.songSelection
        let bw = barWidth
        let content: (Int, Int) -> RegionLayer.RegionContent = { lane, pattern in
            if let slot = effectSlot(lane: lane) {
                return .effect(session.graph.effect(slot)?.patterns[safe: pattern])
            }
            return .notes(session.banks[lane][safe: pattern], melodic: session.voices[lane].generator.isMelodic)
        }
        let group: TrackGroup? = { if case .group(let id) = row { return session.group(id: id) }; return nil }()
        let members = group.map { session.members(of: $0.id) } ?? []
        let memberGroup: TrackGroup? = row.lane.flatMap { session.group(of: $0) }

        Canvas { ctx, size in
            // Hintergrund (deckend, damit eine gezogene Bahn sauber über den anderen liegt)
            let full = Path(CGRect(origin: .zero, size: size))
            switch row {
            case .group:
                ctx.fill(full, with: .color(Theme.column))
                ctx.fill(full, with: .color((group?.swiftColor ?? .gray).opacity(Theme.groupHeaderTint)))
            case .lane(let lane):
                ctx.fill(full, with: .color(Theme.column))
                // Mitglieder: Gruppenfarbe zieht sich über die ganze Bahn – man sieht, was zusammengehört
                if let g = memberGroup { ctx.fill(full, with: .color(g.swiftColor.opacity(Theme.groupTint))) }
                if effectSlot(lane: lane) != nil { ctx.fill(full, with: .color(Theme.effect.opacity(0.05))) }
            }
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)),
                     with: .color(Color.black.opacity(0.35)))
            ctx.fill(Path(CGRect(x: CGFloat(loop.start) * bw, y: 0, width: CGFloat(loop.end - loop.start) * bw,
                                 height: size.height)), with: .color(Theme.cycle.opacity(0.035)))
            for b in 0...bars {
                let x = CGFloat(b) * bw
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)),
                         with: .color(.white.opacity(b % 4 == 0 ? 0.11 : 0.045)))
                if bw >= 48 && b < bars {
                    for q in 1..<4 {
                        ctx.fill(Path(CGRect(x: x + CGFloat(q) * bw / 4, y: 0, width: 1, height: size.height)),
                                 with: .color(.white.opacity(0.02)))
                    }
                }
            }

            guard case .lane(let t) = row else {
                if let group {
                    var shown = song
                    if let d = drag, d.kind == .resize {  // Vorschau beim Verlängern der Gruppe
                        for sel in d.extras + [SongSelection(track: d.sourceTrack, id: d.region.id)] where members.contains(sel.track) {
                            if var r = shown.region(track: sel.track, id: sel.id) {
                                r.length = sel.id == d.region.id ? d.length : (d.previewLength(r, track: sel.track) ?? r.length)
                                shown.place(track: sel.track, r)
                            }
                        }
                    }
                    RegionLayer.drawSummary(members: members, song: shown, row: 0, color: group.swiftColor, in: &ctx, bw: bw)
                }
                return
            }
            let name = session.laneName(t), color = session.laneColor(t), fill = session.laneFill(t)
            // Beim Verschieben: Regionen im Weg rücken schon in der Vorschau zur Seite
            var list = song.tracks[t]
            if let d = drag, d.kind == .move, d.track == t {
                var probe = d.preview
                if d.copy { probe.id = UUID() }
                list = song.makingRoom(track: t, for: probe)
                if !d.copy, d.sourceTrack == t { list.append(d.region) }  // Umriss am alten Platz
            }
            for var r in list {
                if let len = drag?.previewLength(r, track: t) { r.length = len }  // wächst mit
                let dragged = drag != nil && drag?.kind != .draw && drag?.region.id == r.id
                if dragged && drag?.copy == false {
                    // Während des Verschiebens bleibt nur der Umriss am alten Platz
                    ctx.stroke(Path(roundedRect: RegionLayer.rect(r, row: 0, bw: bw), cornerRadius: 4),
                               with: .color(color.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    continue
                }
                RegionLayer.draw(r, row: 0, in: &ctx, bw: bw, content: content(t, r.pattern),
                                 title: RegionLayer.title(r, name: name, bw: bw),
                                 color: color, fill: fill, selected: selection?.id == r.id && drag == nil, ghost: false)
            }
            if let d = drag, d.track == t {
                let source = d.kind == .draw ? d.track : d.sourceTrack
                let r = d.preview
                RegionLayer.draw(r, row: 0, in: &ctx, bw: bw, content: content(source, r.pattern),
                                 title: (d.copy ? "+ " : "") + RegionLayer.title(r, name: session.laneName(d.track), bw: bw),
                                 color: session.laneColor(d.track), fill: session.laneFill(d.track), selected: true, ghost: true)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Zeichenhilfen für Regionen: farbige Blöcke mit Pattern-Nummer und Notenvorschau; Wiederholungen als Kerben.
private enum RegionLayer {
    /// Je Mitglied eine schmale Leiste mit seinen Regionen
    static func drawSummary(members: [Int], song: Song, row: Int, color: Color, in ctx: inout GraphicsContext, bw: CGFloat) {
        guard !members.isEmpty else { return }
        let top = CGFloat(row) * M.laneHeight + 6
        let h = M.laneHeight - 12
        let stripe = min(8, h / CGFloat(members.count))
        let total = stripe * CGFloat(members.count)
        var bars = Path()
        for (i, t) in members.enumerated() {
            let y = top + (h - total) / 2 + CGFloat(i) * stripe
            for r in song.tracks[t] {
                bars.addRoundedRect(in: CGRect(x: CGFloat(r.bar) * bw + 1, y: y + 0.5,
                                               width: max(2, CGFloat(r.length) * bw - 2), height: max(1, stripe - 1.5)),
                                    cornerSize: CGSize(width: 1.5, height: 1.5))
            }
        }
        ctx.fill(bars, with: .color(color.opacity(0.5)))
    }

    static func title(_ r: SongRegion, name: String, bw: CGFloat) -> String {
        CGFloat(r.length) * bw > 70 ? "\(name) \(r.pattern.patternName)" : r.pattern.patternName
    }

    enum RegionContent {
        case notes(TrackPattern?, melodic: Bool)
        case effect(EffectPattern?)
    }

    static func rect(_ r: SongRegion, row: Int, bw: CGFloat) -> CGRect {
        CGRect(x: CGFloat(r.bar) * bw + 1, y: CGFloat(row) * M.laneHeight + 3,
               width: max(3, CGFloat(r.length) * bw - 2), height: M.laneHeight - 7)
    }

    static func draw(_ r: SongRegion, row: Int, in ctx: inout GraphicsContext, bw: CGFloat,
                     content: RegionContent, title: String, color: Color, fill: Color, selected: Bool, ghost: Bool) {
        let rect = rect(r, row: row, bw: bw)
        let shape = Path(roundedRect: rect, cornerRadius: 4)
        // Ruhig: dunkle Fläche wie ein Maschinen-Kasten, Farbe nur als Streifen links und Rand
        ctx.opacity = ghost ? 0.7 : 1
        ctx.fill(shape, with: .color(fill))
        if selected { ctx.fill(shape, with: .color(color.opacity(0.22))) }
        ctx.drawLayer { l in
            l.clip(to: shape)
            l.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: M.regionHeader)),
                   with: .color(Color.white.opacity(0.06)))
            l.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: 3, height: rect.height)), with: .color(color))
            switch content {
            case .notes(let pattern?, let melodic):
                drawNotes(pattern, region: r, melodic: melodic, in: &l, rect: rect, bw: bw)
            case .effect(let pattern?):
                drawSteps(pattern, region: r, in: &l, rect: rect, bw: bw)
            default:
                break
            }
            if rect.width > 14 {
                l.draw(Text(title).font(.system(size: 10, weight: .semibold)).foregroundColor(.white.opacity(0.85)),
                       at: CGPoint(x: rect.minX + 6, y: rect.minY + 1), anchor: .topLeading)
            }
        }
        ctx.stroke(shape, with: .color(selected ? Theme.accent : color.opacity(0.55)), lineWidth: selected ? 1.5 : 1)
        if selected && rect.width > 16 {
            // Griff zum Verlängern
            let grip = CGRect(x: rect.maxX - 5, y: rect.midY - 6, width: 2, height: 12)
            ctx.fill(Path(roundedRect: grip, cornerRadius: 1), with: .color(.white.opacity(0.8)))
        }
    }

    /// Effekt-Schritte als kleine Striche (Höhe = Wert), alle Regler übereinander
    private static func drawSteps(_ p: EffectPattern, region r: SongRegion, in ctx: inout GraphicsContext,
                                  rect: CGRect, bw: CGFloat) {
        let top = rect.minY + M.regionHeader + 2
        let bottom = rect.maxY - 3
        let h = bottom - top
        guard h > 4 else { return }
        let rowW = bw / CGFloat(rowsPerBar)
        let len = max(1, p.length)
        var marks = Path()
        var notches = Path()
        for i in 0..<(r.length * rowsPerBar) {
            let x = rect.minX + CGFloat(i) * rowW
            let local = i % len
            if local == 0 && i > 0 && CGFloat(len) * rowW >= 6 {
                notches.addRect(CGRect(x: x, y: top - 2, width: 1, height: h + 2))
            }
            for k in 0..<EffectPattern.paramCount {
                guard let v = p[k, local] else { continue }
                marks.addRect(CGRect(x: x, y: bottom - 2 - CGFloat(v) * (h - 2), width: max(1.5, rowW * 0.8), height: 2))
            }
        }
        ctx.fill(notches, with: .color(.white.opacity(0.1)))
        ctx.fill(marks, with: .color(.white.opacity(0.5)))
    }

    /// Noten als Striche (Höhe = Velocity) bzw. bei Synth-Spuren als Pianorolle (Höhe = Tonhöhe);
    /// jede Wiederholung des Patterns bekommt eine Kerbe.
    private static func drawNotes(_ p: TrackPattern, region r: SongRegion, melodic: Bool, in ctx: inout GraphicsContext,
                                  rect: CGRect, bw: CGFloat) {
        let top = rect.minY + M.regionHeader + 2
        let bottom = rect.maxY - 3
        let h = bottom - top
        guard h > 4 else { return }
        let rowW = bw / CGFloat(rowsPerBar)
        let rows = r.length * rowsPerBar
        let len = max(1, p.length)
        var notes = Path()
        var notches = Path()
        let noteW = max(1, rowW * 0.7)
        let showNotches = CGFloat(len) * rowW >= 6
        // Tonhöhenbereich der Pianorolle (mindestens eine Oktave)
        let pitches = p.cells.prefix(len).filter(\.hasTrigger).map(\.pitch)
        let low = pitches.min() ?? 0
        let span = max(12, (pitches.max() ?? 0) - low)
        for i in 0..<rows {
            let x = rect.minX + CGFloat(i) * rowW
            let local = i % len
            if local == 0 && i > 0 && showNotches {
                notches.addRect(CGRect(x: x, y: top - 2, width: 1, height: h + 2))
            }
            let cell = p.cells[local]
            guard cell.hasTrigger else { continue }
            if melodic {
                let y = bottom - 2.5 - CGFloat(cell.pitch - low) / CGFloat(span) * (h - 2.5)
                notes.addRect(CGRect(x: x, y: y, width: max(2, rowW * 0.95), height: 2.5))
            } else {
                let nh = h * (0.25 + 0.75 * CGFloat(cell.velocity) / 255)
                notes.addRect(CGRect(x: x, y: bottom - nh, width: noteW, height: nh))
            }
        }
        ctx.fill(notches, with: .color(.white.opacity(0.1)))
        ctx.fill(notes, with: .color(.white.opacity(0.5)))
    }
}

/// Weiße Linie an der Abspielposition (läuft mit), gestoppt: gedimmt an der Startposition.
private struct PlayheadLine: View {
    @Environment(Session.self) private var session
    let barWidth: CGFloat

    var body: some View {
        let row = session.playMode == .song ? session.live.songRow : -1
        let position = session.songPosition
        let bw = barWidth
        Canvas { ctx, size in
            let x = row >= 0 ? CGFloat(row) / CGFloat(rowsPerBar) * bw : CGFloat(position) * bw
            ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1.5, height: size.height)),
                     with: .color(.white.opacity(row >= 0 ? 0.85 : 0.3)))
        }
        .allowsHitTesting(false)
    }
}

private struct ArrangeStatusLine: View {
    @Environment(Session.self) private var session

    var body: some View {
        HStack(spacing: 12) {
            if let sel = session.songSelection, let r = session.song.region(track: sel.track, id: sel.id) {
                Text("\(session.laneName(sel.track)) · Pattern \(r.pattern.patternName) · Takt \(r.bar + 1)–\(r.end) (\(r.length))")
            } else {
                Text("Start: Takt \(session.songPosition + 1) · Loop \(session.song.loopStart + 1)–\(session.song.loopEnd)")
            }
            Spacer()
            Text("Ziehen = verschieben · ⌥ = kopieren · rechte Kante = Länge · leere Fläche ziehen = neue Region · Doppelklick = Pattern öffnen · ⌫ löschen · ⌘D duplizieren")
                .lineLimit(1)
                .truncationMode(.head)
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Theme.panel)
    }
}

// MARK: - Inspector

struct SongInspector: View {
    @Environment(Session.self) private var session

    var body: some View {
        let song = session.song
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Arrangement").font(.system(size: 16, weight: .semibold))

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "Wiedergabe")
                    Picker("Modus", selection: Binding(get: { session.playMode }, set: { session.setPlayMode($0) })) {
                        ForEach(PlayMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(session.playMode == .song
                         ? "Das Arrangement bestimmt, welche Patterns wann spielen."
                         : "Jede Spur wiederholt ihr gerade bearbeitetes Pattern.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    HStack {
                        Text("Loop").foregroundStyle(.secondary)
                        Spacer()
                        Stepper("Takt \(song.loopStart + 1)", value: Binding(
                            get: { song.loopStart },
                            set: { session.setLoop(start: $0, end: max($0 + 1, song.loopEnd)) }), in: 0...(maxBars - 1))
                        Stepper("bis \(song.loopEnd)", value: Binding(
                            get: { song.loopEnd },
                            set: { session.setLoop(start: song.loopStart, end: $0) }), in: (song.loopStart + 1)...maxBars)
                    }
                    .font(.system(size: 11))
                    .monospacedDigit()
                }

                Divider()
                RegionSection()
                Divider()
                PatternPalette()
                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    SectionTitle(text: "So geht's")
                    ForEach([
                        "Patterns aus der Palette ins Arrangement ziehen.",
                        "Auf leerer Fläche ziehen zeichnet eine neue Region (mit dem gewählten Pattern der Spur).",
                        "Region ziehen = verschieben (Regionen im Weg rücken zur Seite), mit ⌥ = kopieren, auch auf andere Spuren.",
                        "Rechte Kante ziehen = länger/kürzer – das Pattern wiederholt sich (Kerben).",
                        "Doppelklick öffnet das Pattern im Tracker, ↩ ebenso.",
                        "Lineal oben (gelb) = Loop-Bereich, darunter = Startposition.",
                        "← → verschiebt, ⇧← → ändert die Länge, ⌫ löscht, ⌘D dupliziert.",
                    ], id: \.self) { Text("• " + $0).font(.system(size: 10)).foregroundStyle(.secondary) }
                }
            }
            .padding(14)
        }
        .background(Theme.panel)
    }
}

/// Einstellungen der ausgewählten Region
private struct RegionSection: View {
    @Environment(Session.self) private var session

    var body: some View {
        if let sel = session.songSelection, let r = session.song.region(track: sel.track, id: sel.id) {
            let t = sel.track
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "Region · \(session.laneName(t))")
                HStack {
                    Text("Pattern").foregroundStyle(.secondary)
                    Spacer()
                    Picker("Pattern", selection: Binding(get: { r.pattern },
                                                         set: { session.setRegionPattern(track: t, id: r.id, pattern: $0) })) {
                        ForEach(0..<session.patternCount(lane: t), id: \.self) { p in
                            Text("\(p.patternName) · \(session.laneContent(t, pattern: p))").tag(p)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
                Stepper("Start: Takt \(r.bar + 1)", value: Binding(
                    get: { r.bar },
                    set: { session.moveRegion(track: t, id: r.id, toTrack: t, bar: $0) }), in: 0...(maxBars - r.length))
                Stepper("Länge: \(r.length) \(r.length == 1 ? "Takt" : "Takte")", value: Binding(
                    get: { r.length },
                    set: { session.resizeRegion(track: t, id: r.id, length: $0) }), in: 1...(maxBars - r.bar))
                HStack {
                    Button("Öffnen") { session.openRegion(track: t, id: r.id) }
                        .help(effectSlot(lane: t) == nil ? "Pattern im Tracker bearbeiten" : "Effekt-Pattern in der Maschinen-Ansicht bearbeiten")
                    Button("Duplizieren") { session.duplicateRegion(track: t, id: r.id) }
                    Button("Eigenes Pattern") { session.makeRegionUnique(track: t, id: r.id) }
                        .help("Kopiert das Pattern, damit du nur diese Region verändern kannst")
                    Spacer()
                    Button {
                        session.deleteRegion(track: t, id: r.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .help("Region löschen")
                }
                .controlSize(.small)
            }
            .font(.system(size: 11))
            .monospacedDigit()
        } else {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(text: "Region")
                Text("Keine Region ausgewählt – klick einen Block im Arrangement an.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }
}

/// Alle Patterns aller Spuren als Chips zum Ziehen.
private struct PatternPalette: View {
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Patterns")
            Text("Ins Arrangement ziehen · Klick wählt zum Zeichnen · Doppelklick bearbeitet")
                .font(.system(size: 10)).foregroundStyle(.secondary)
            ForEach(session.songLanes, id: \.self) { t in
                HStack(alignment: .top, spacing: 6) {
                    Text(session.laneName(t))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .frame(width: 58, alignment: .leading)
                        .padding(.top, 2)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 28, maximum: 34), spacing: 4)],
                              alignment: .leading, spacing: 4) {
                        ForEach(0..<session.patternCount(lane: t), id: \.self) { p in
                            PatternChip(track: t, pattern: p)
                        }
                        NewPatternChip(track: t)
                    }
                }
            }
        }
    }
}

private struct PatternChip: View {
    @Environment(Session.self) private var session
    let track: Int
    let pattern: Int

    var body: some View {
        let selected = session.editPattern(lane: track) == pattern
        let content = session.laneContent(track, pattern: pattern)
        let empty = content.hasPrefix("0 ")
        let color = session.laneColor(track)
        let label = Text(pattern.patternName)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .frame(width: 28, height: 18)
            .foregroundStyle(selected ? Color.black : Color.primary)
            .background(color.opacity(selected ? 0.95 : (empty ? 0.15 : 0.35)))
            .clipShape(RoundedRectangle(cornerRadius: 3))
        label
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.7), lineWidth: 1))
            .contentShape(Rectangle())
            .draggable(PatternDrag.payload(track: track, pattern: pattern)) { label }
            .onTapGesture(count: 2) { session.openLanePattern(track, pattern) }
            .onTapGesture { session.selectLanePattern(track, pattern) }
            .help("Pattern \(pattern.patternName): \(content)")
    }
}

private struct NewPatternChip: View {
    let track: Int

    var body: some View {
        let label = Image(systemName: "plus")
            .font(.system(size: 9, weight: .bold))
            .frame(width: 28, height: 18)
            .foregroundStyle(.secondary)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 3))
        label
            .overlay(RoundedRectangle(cornerRadius: 3)
                .stroke(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            .draggable(PatternDrag.payload(track: track, pattern: nil)) { label }
            .help("Ziehen: Region mit neuem, leerem Pattern anlegen")
    }
}

