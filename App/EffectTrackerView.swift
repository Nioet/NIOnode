import MusikEngine
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Effekt-Patterns im Tracker-Look (wie Buzz): je Effekt-Maschine eine Spaltengruppe,
/// je Regler eine Spalte mit Hex-Werten 00–FF. Leere Schritte (··) lassen den Regler, wo er ist.
struct EffectTrackerView: View {
    @Environment(Session.self) private var session
    @FocusState private var focused: Bool
    @State private var entry = Entry()

    struct Entry: Equatable {
        var slot = -1, param = -1, row = -1
        var digits: [Int] = []
    }

    var body: some View {
        let layout = EffectTrackerLayout(effects: session.graph.effects)
        VStack(spacing: 0) {
            if layout.groups.isEmpty {
                ContentUnavailableView("Keine Effekt-Maschinen",
                                       systemImage: "slider.horizontal.3",
                                       description: Text("Leg in der Maschinen-Ansicht (⌘2) einen Effekt an – seine Patterns erscheinen dann hier."))
            } else {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        EffectTrackerHeader(layout: layout)
                        Divider()
                        ScrollViewReader { proxy in
                            ScrollView(.vertical) {
                                ZStack(alignment: .topLeading) {
                                    EffectTrackerGrid(layout: layout, patterns: layout.groups.map { session.graph.effect($0.slot)?.currentPattern })
                                        .equatable()
                                    EffectTrackerOverlay(layout: layout)
                                    VStack(spacing: 0) {
                                        ForEach(0..<maxRows, id: \.self) { row in
                                            Color.clear.frame(height: TrackerMetrics.rowHeight).id(row)
                                        }
                                    }
                                    .allowsHitTesting(false)
                                }
                                .frame(width: layout.totalWidth, height: TrackerMetrics.totalHeight, alignment: .topLeading)
                                .contentShape(Rectangle())
                                .gesture(SpatialTapGesture().onEnded { tap(at: $0.location, layout: layout) })
                            }
                            .onChange(of: session.effectCursor.row) { _, row in proxy.scrollTo(row) }
                        }
                    }
                    .frame(minWidth: layout.totalWidth, alignment: .leading)
                }
            }
            EffectStatusLine(focused: focused)
        }
        .background(Theme.background)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { handleKey($0, layout: layout) }
        .onAppear {
            focused = true
            ensureCursor(layout)
        }
    }

    // MARK: Cursor

    private var cursor: EffectCursor { session.effectCursor }

    private func ensureCursor(_ layout: EffectTrackerLayout) {
        guard !layout.groups.isEmpty else { return }
        if layout.index(of: cursor.slot) == nil {
            session.setEffectCursor(slot: layout.groups[0].slot, param: 0, row: 0)
        } else {
            session.setEffectCursor(slot: cursor.slot, param: cursor.param, row: cursor.row)
        }
    }

    private func length(_ slot: Int) -> Int { session.graph.effect(slot)?.currentPattern?.length ?? 16 }

    private func tap(at p: CGPoint, layout: EffectTrackerLayout) {
        focused = true
        guard let hit = layout.hit(p), hit.row < length(layout.groups[hit.group].slot) else { return }
        session.setEffectCursor(slot: layout.groups[hit.group].slot, param: hit.param, row: hit.row)
        entry = Entry()
    }

    // MARK: Tastatur

    private func handleKey(_ press: KeyPress, layout: EffectTrackerLayout) -> KeyPress.Result {
        if press.modifiers.contains(.command) { return .ignored }
        guard let g = layout.index(of: cursor.slot) else { return .ignored }
        let group = layout.groups[g]
        #if os(macOS)
        if let event = NSApp.currentEvent, event.type == .keyDown {
            if event.keyCode == 51 { clearRow(); return .handled }
            if event.keyCode == 117 { clearField(); return .handled }
        }
        #endif
        if press.characters == "\u{8}" { clearRow(); return .handled }
        switch press.key {
        case .upArrow: setRow(cursor.row - 1)
        case .downArrow: setRow(cursor.row + 1)
        case .pageUp: setRow(cursor.row - 16)
        case .pageDown: setRow(cursor.row + 16)
        case .home: setRow(0)
        case .end: setRow(length(cursor.slot) - 1)
        case .leftArrow:
            if cursor.param > 0 {
                move(slot: cursor.slot, param: cursor.param - 1)
            } else if g > 0 {
                move(slot: layout.groups[g - 1].slot, param: layout.groups[g - 1].params - 1)
            }
        case .rightArrow:
            if cursor.param < group.params - 1 {
                move(slot: cursor.slot, param: cursor.param + 1)
            } else if g + 1 < layout.groups.count {
                move(slot: layout.groups[g + 1].slot, param: 0)
            }
        case .tab:
            let next = (g + (press.modifiers.contains(.shift) ? -1 : 1) + layout.groups.count) % layout.groups.count
            move(slot: layout.groups[next].slot, param: min(cursor.param, layout.groups[next].params - 1))
        case .space: session.togglePlay()
        case .delete: clearRow()
        case .deleteForward: clearField()
        default:
            guard let ch = press.characters.lowercased().first else { return .ignored }
            switch ch {
            case ".": clearField()
            case "<": session.editStep = max(0, session.editStep - 1)
            case ">": session.editStep = min(16, session.editStep + 1)
            default:
                guard let digit = ch.hexDigitValue else { return .ignored }
                enterDigit(digit)
            }
        }
        return .handled
    }

    private func setRow(_ row: Int) {
        let len = length(cursor.slot)
        session.setEffectCursor(slot: cursor.slot, param: cursor.param, row: ((row % len) + len) % len)
        entry = Entry()
    }

    private func move(slot: Int, param: Int) {
        session.setEffectCursor(slot: slot, param: param, row: min(cursor.row, length(slot) - 1))
        entry = Entry()
    }

    private func advance() {
        entry = Entry()
        guard session.editStep > 0 else { return }
        setRow(cursor.row + session.editStep)
    }

    private func clearRow() {
        session.clearEffectRow(slot: cursor.slot, row: cursor.row)
        advance()
    }

    private func clearField() {
        session.setEffectStep(slot: cursor.slot, param: cursor.param, row: cursor.row, nil)
        advance()
    }

    /// Zwei Hex-Ziffern = ein Wert. Die erste Ziffer allein setzt schon ungefähr (8 → 88).
    private func enterDigit(_ d: Int) {
        let c = cursor
        if entry.slot != c.slot || entry.param != c.param || entry.row != c.row { entry = Entry(slot: c.slot, param: c.param, row: c.row) }
        entry.digits.append(d)
        let value = entry.digits.count == 1 ? d * 0x11 : entry.digits[0] * 16 + entry.digits[1]
        session.setEffectStep(slot: c.slot, param: c.param, row: c.row, Float(value) / 255,
                              undoable: entry.digits.count == 1)
        if entry.digits.count >= 2 { advance() }
    }
}

// MARK: - Maße

/// Spaltengruppen: eine je Effekt-Maschine, darin eine 4 Zeichen breite Spalte je Regler.
struct EffectTrackerLayout: Equatable {
    struct Group: Equatable {
        let slot: Int
        let params: Int
        let x: CGFloat
        let width: CGFloat
    }

    static let paramChars = 4
    static let minChars = 16
    static var paramWidth: CGFloat { TrackerMetrics.charWidth * CGFloat(paramChars) }

    let groups: [Group]
    let totalWidth: CGFloat

    init(effects: [EffectMachine]) {
        var x = TrackerMetrics.rowNumberWidth
        var g: [Group] = []
        for m in effects {
            let n = m.kind.paramCount
            let w = max(CGFloat(n) * Self.paramWidth, CGFloat(Self.minChars) * TrackerMetrics.charWidth) + 6
            g.append(Group(slot: m.id, params: n, x: x, width: w))
            x += w + TrackerMetrics.charWidth * CGFloat(TrackerMetrics.gapChars)
        }
        groups = g
        totalWidth = x
    }

    func index(of slot: Int) -> Int? { groups.firstIndex { $0.slot == slot } }

    func paramX(_ group: Group, _ param: Int) -> CGFloat { group.x + 3 + CGFloat(param) * Self.paramWidth }

    func hit(_ p: CGPoint) -> (group: Int, param: Int, row: Int)? {
        guard let g = groups.firstIndex(where: { p.x >= $0.x && p.x < $0.x + $0.width }) else { return nil }
        let row = Int(p.y / TrackerMetrics.rowHeight)
        guard (0..<maxRows).contains(row) else { return nil }
        let param = Int((p.x - groups[g].x - 3) / Self.paramWidth).clamped(to: 0...(groups[g].params - 1))
        return (g, param, row)
    }
}

/// Kurzname eines Reglers für den Spaltenkopf (4 Zeichen)
private func shortLabel(_ kind: MachineKind, _ param: Int) -> String {
    String(kind.label(param).prefix(EffectTrackerLayout.paramChars))
}

/// 00–FF oder ·· für leer
private func hexText(_ v: Float?) -> String {
    guard let v else { return "··" }
    return String(format: "%02X", Int((v * 255).rounded()))
}

// MARK: - Köpfe

private struct EffectTrackerHeader: View {
    @Environment(Session.self) private var session
    let layout: EffectTrackerLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: layout.totalWidth, height: 58)
            ForEach(layout.groups, id: \.slot) { g in
                if let m = session.graph.effect(g.slot) {
                    EffectGroupHeader(machine: m, group: g, layout: layout)
                        .frame(width: g.width, height: 58, alignment: .topLeading)
                        .offset(x: g.x)
                }
            }
        }
        .background(Theme.panel)
    }
}

private struct EffectGroupHeader: View {
    @Environment(Session.self) private var session
    let machine: EffectMachine
    let group: EffectTrackerLayout.Group
    let layout: EffectTrackerLayout

    var body: some View {
        let slot = machine.id
        let selected = session.effectCursor.slot == slot
        let count = machine.patterns.count
        let index = machine.editPattern
        let playing = session.isPlaying && count > 0 && session.live.effectPatterns[slot] == index
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                Text(machine.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? Theme.accent : .primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                HStack(spacing: 0) {
                    Button { session.selectEffectPattern(slot: slot, index - 1) } label: {
                        Image(systemName: "chevron.left").font(.system(size: 8, weight: .bold)).frame(width: 12, height: 14)
                    }
                    .disabled(index <= 0)
                    Text(count == 0 ? "––" : index.patternName)
                        .font(Theme.monoSmall)
                        .foregroundStyle(playing ? Theme.accent : .primary)
                        .frame(width: 18)
                    Button {
                        if index + 1 < count {
                            session.selectEffectPattern(slot: slot, index + 1)
                        } else {
                            session.newEffectPattern(slot: slot)
                        }
                    } label: {
                        Image(systemName: index + 1 < count ? "chevron.right" : "plus").font(.system(size: 8, weight: .bold))
                            .frame(width: 12, height: 14)
                    }
                    .disabled(index + 1 >= maxEffectPatterns)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Effekt-Pattern \(count == 0 ? "–" : index.patternName) von \(count) – ◂ ▸ wechseln, + legt ein neues an (Rechtsklick: mehr)")
                .contextMenu {
                    Button("Neues leeres Pattern") { session.newEffectPattern(slot: slot) }
                    Button("Pattern duplizieren") { session.duplicateEffectPattern(slot: slot) }
                        .disabled(count == 0)
                    Divider()
                    Button("Pattern löschen", role: .destructive) { session.deleteEffectPattern(slot: slot) }
                        .disabled(count == 0)
                }
            }
            HStack(spacing: 4) {
                Text(machine.kind.name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 2)
                Menu {
                    ForEach([4, 8, 12, 16, 24, 32, 48, 64], id: \.self) { n in
                        Button("\(n) Schritte") { session.setEffectPatternLength(slot: slot, n) }
                    }
                } label: {
                    Text("\(machine.currentPattern?.length ?? 16)").font(Theme.monoSmall)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(count == 0)
                .help("Länge des Effekt-Patterns in 16teln")
            }
            // Spaltenköpfe: Kurzname je Regler
            ZStack(alignment: .topLeading) {
                ForEach(0..<group.params, id: \.self) { p in
                    Text(shortLabel(machine.kind, p))
                        .font(Theme.monoSmall)
                        .foregroundStyle(selected && session.effectCursor.param == p ? Theme.accent : .secondary)
                        .help(machine.kind.label(p))
                        .offset(x: layout.paramX(group, p) - group.x - 4)
                }
            }
            .frame(height: 12, alignment: .topLeading)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 5)
        .background(selected ? Theme.accent.opacity(0.08) : Color.clear)
        .overlay(alignment: .top) { Rectangle().fill(Theme.effect.opacity(0.8)).frame(height: 2) }  // Maschinenfarbe
        .contentShape(Rectangle())
        .onTapGesture {
            session.setEffectCursor(slot: slot, param: min(session.effectCursor.param, group.params - 1),
                                    row: min(session.effectCursor.row, (machine.currentPattern?.length ?? 16) - 1))
        }
    }
}

// MARK: - Raster

private struct EffectTrackerGrid: View, Equatable {
    let layout: EffectTrackerLayout
    let patterns: [EffectPattern?]

    var body: some View {
        Canvas(rendersAsynchronously: false) { ctx, size in
            let rh = TrackerMetrics.rowHeight
            let pw = EffectTrackerLayout.paramWidth
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.background))
            for row in 0..<maxRows {
                let y = TrackerMetrics.rowY(row)
                let shade = row % 16 == 0 ? Theme.barRow : (row % 4 == 0 ? Theme.beatRow : Theme.column)
                let number = Text(String(format: "%02d", row))
                    .font(Theme.mono)
                    .foregroundColor(row % 4 == 0 ? Theme.rowNumber.opacity(1.6) : Theme.rowNumber)
                ctx.draw(number, at: CGPoint(x: 6, y: y + rh / 2), anchor: .leading)

                for (g, group) in layout.groups.enumerated() {
                    let pattern = patterns[g]
                    guard row < (pattern?.length ?? 16) else { continue }
                    ctx.fill(Path(CGRect(x: group.x, y: y, width: group.width, height: rh)), with: .color(shade))
                    for k in 0..<group.params {
                        let x = layout.paramX(group, k)
                        let v = pattern?[k, row]
                        if let v {
                            // Wert zusätzlich als feiner Balken – so sieht man Fahrten auf einen Blick
                            let bar = CGRect(x: x - 1, y: y + rh - 3, width: max(1, (pw - 4) * CGFloat(v)), height: 2)
                            ctx.fill(Path(bar), with: .color(Theme.accent.opacity(0.55)))
                        }
                        ctx.draw(Text(hexText(v)).font(Theme.mono).foregroundColor(v == nil ? Theme.dot : Theme.velocity),
                                 at: CGPoint(x: x, y: y + rh / 2 - 1), anchor: .leading)
                    }
                }
            }
            for (g, group) in layout.groups.enumerated() {
                let y = TrackerMetrics.rowY(patterns[g]?.length ?? 16)
                ctx.fill(Path(CGRect(x: group.x, y: y, width: group.width, height: 1.5)), with: .color(Theme.accent.opacity(0.5)))
            }
        }
        .frame(width: layout.totalWidth, height: TrackerMetrics.totalHeight)
    }
}

private struct EffectTrackerOverlay: View {
    @Environment(Session.self) private var session
    let layout: EffectTrackerLayout

    var body: some View {
        let cursor = session.effectCursor
        let playing = session.isPlaying
        let rows = layout.groups.map { g -> (Int, Int) in
            let m = session.graph.effect(g.slot)
            let len = m?.currentPattern?.length ?? 16
            let pos = session.live.effectPatterns[g.slot] == m?.editPattern ? session.live.effectPositions[g.slot] : -1
            return (len, pos)
        }
        Canvas { ctx, _ in
            let rh = TrackerMetrics.rowHeight
            if let g = layout.index(of: cursor.slot) {
                let group = layout.groups[g]
                ctx.fill(Path(CGRect(x: group.x, y: 0, width: group.width, height: TrackerMetrics.rowY(rows[g].0))),
                         with: .color(Theme.accent.opacity(0.05)))
            }
            if playing {
                for (g, group) in layout.groups.enumerated() {
                    let (len, pos) = rows[g]
                    guard pos >= 0, pos < len else { continue }
                    let y = TrackerMetrics.rowY(pos)
                    ctx.fill(Path(CGRect(x: group.x, y: y, width: group.width, height: rh)), with: .color(Theme.playhead))
                    ctx.fill(Path(CGRect(x: group.x, y: y, width: 2, height: rh)), with: .color(Theme.accent))
                }
            }
            if let g = layout.index(of: cursor.slot) {
                let group = layout.groups[g]
                let y = TrackerMetrics.rowY(cursor.row)
                ctx.stroke(Path(CGRect(x: group.x, y: y, width: group.width, height: rh)),
                           with: .color(Theme.accent.opacity(0.35)), lineWidth: 1)
                let field = CGRect(x: layout.paramX(group, cursor.param) - 1, y: y + 1,
                                   width: TrackerMetrics.charWidth * 2 + 2, height: rh - 2)
                ctx.fill(Path(roundedRect: field, cornerRadius: 2), with: .color(Theme.accent.opacity(0.35)))
                ctx.stroke(Path(roundedRect: field, cornerRadius: 2), with: .color(Theme.accent), lineWidth: 1)
            }
        }
        .frame(width: layout.totalWidth, height: TrackerMetrics.totalHeight)
        .allowsHitTesting(false)
    }
}

// MARK: - Statuszeile

private struct EffectStatusLine: View {
    @Environment(Session.self) private var session
    let focused: Bool

    var body: some View {
        let c = session.effectCursor
        let machine = session.graph.effect(c.slot)
        let value = machine?.currentPattern?[c.param, c.row]
        HStack(spacing: 14) {
            if let machine {
                Circle().fill(Theme.velocity).frame(width: 7, height: 7)
                Text("\(machine.name) · \(machine.kind.label(c.param)) · Zeile \(String(format: "%02d", c.row)): "
                     + (value.map { machine.kind.display(c.param, $0) } ?? "leer (Regler bleibt)"))
            }
            Text("Schritt \(session.editStep)  (< >)")
            Spacer()
            Text(!focused ? "Klick ins Raster, um zu bearbeiten"
                 : "Hex 00–FF tippen · ⌫ Zeile leeren · . Wert löschen · Tab nächster Effekt · Leertaste Play")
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

// MARK: - Umschalter Spuren / Effekte

struct PatternAreaBar: View {
    @Environment(Session.self) private var session

    var body: some View {
        @Bindable var session = session
        HStack(spacing: 10) {
            Picker("", selection: $session.patternArea) {
                Text("Spuren").tag(PatternArea.tracks)
                Text("Effekte (\(session.graph.effects.count))").tag(PatternArea.effects)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text(session.patternArea == .tracks
                 ? "Noten der 8 Spuren"
                 : "Regler der Effekt-Maschinen im Takt bewegen – leere Schritte lassen den Regler, wo er ist")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.panel)
    }
}

#if DEBUG
extension EffectTrackerView {
    /// Nur für Debug-Snapshots: Köpfe und Raster ohne ScrollView
    static func debugGrid(session: Session) -> some View {
        let layout = EffectTrackerLayout(effects: session.graph.effects)
        return VStack(alignment: .leading, spacing: 0) {
            EffectTrackerHeader(layout: layout)
            ZStack(alignment: .topLeading) {
                EffectTrackerGrid(layout: layout, patterns: layout.groups.map { session.graph.effect($0.slot)?.currentPattern })
                EffectTrackerOverlay(layout: layout)
            }
            .frame(height: TrackerMetrics.rowHeight * 34, alignment: .top)
            .clipped()
        }
        .environment(session)
    }
}
#endif
