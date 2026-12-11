import MusikEngine
import SwiftUI
#if os(macOS)
import AppKit
#endif

enum MachineMetrics {
    static let box = CGSize(width: 136, height: 50)
    static let minCanvas = CGSize(width: 1150, height: 620)
    static let space = "machines"
}

extension Point {
    var cg: CGPoint { CGPoint(x: x, y: y) }
}

extension Connection {
    var key: String { "\(from)>\(to)" }
}

/// Kabel zwischen Kästen: docken an der Seite an, die dem anderen Kasten zugewandt ist,
/// und verlassen sie senkrecht – so verrenken sich die Kurven nicht. Mehrere Kabel an derselben
/// Seite werden nebeneinander aufgefächert, in der Reihenfolge ihrer Gegenstücke (keine Kreuzungen).
enum WireGeometry {
    struct Curve {
        let start, c1, c2, end: CGPoint
        var path: Path {
            var p = Path()
            p.move(to: start)
            p.addCurve(to: end, control1: c1, control2: c2)
            return p
        }
        var mid: CGPoint {
            CGPoint(x: 0.125 * start.x + 0.375 * c1.x + 0.375 * c2.x + 0.125 * end.x,
                    y: 0.125 * start.y + 0.375 * c1.y + 0.375 * c2.y + 0.125 * end.y)
        }
        var midAngle: Double {
            let dx = 0.75 * (c1.x - start.x) + 1.5 * (c2.x - c1.x) + 0.75 * (end.x - c2.x)
            let dy = 0.75 * (c1.y - start.y) + 1.5 * (c2.y - c1.y) + 0.75 * (end.y - c2.y)
            return atan2(dy, dx)
        }
    }

    enum Side {
        case left, right, top, bottom

        var normal: CGVector {
            switch self {
            case .left: CGVector(dx: -1, dy: 0)
            case .right: CGVector(dx: 1, dy: 0)
            case .top: CGVector(dx: 0, dy: -1)
            case .bottom: CGVector(dx: 0, dy: 1)
            }
        }
        var horizontal: Bool { self == .left || self == .right }
    }

    /// Waagerecht wird bevorzugt (Signalfluss links → rechts), senkrecht nur bei übereinander liegenden Kästen.
    private static let horizontalBias: CGFloat = 24

    /// Welche Seiten einander zugewandt sind. `targetSize` = Größe des Ziels (Punkt beim Ziehen: .zero).
    static func sides(from a: CGPoint, to b: CGPoint, targetSize: CGSize = MachineMetrics.box) -> (Side, Side) {
        let box = MachineMetrics.box
        let dx = b.x - a.x, dy = b.y - a.y
        let gapX = abs(dx) - (box.width + targetSize.width) / 2
        let gapY = abs(dy) - (box.height + targetSize.height) / 2
        // Seitlich, sobald zwischen den Kästen waagerecht Platz ist – senkrecht nur bei übereinander stehenden
        // Kästen (sonst liefe das Kabel durch die Nachbarn in derselben Spalte)
        if gapX >= horizontalBias || gapX + horizontalBias >= gapY || (gapX < 0 && gapY < 0) {
            return dx >= 0 ? (.right, .left) : (.left, .right)
        }
        return dy >= 0 ? (.bottom, .top) : (.top, .bottom)
    }

    static func anchor(_ c: CGPoint, _ side: Side, offset: CGFloat = 0) -> CGPoint {
        let box = MachineMetrics.box
        switch side {
        case .left: return CGPoint(x: c.x - box.width / 2, y: c.y + offset)
        case .right: return CGPoint(x: c.x + box.width / 2, y: c.y + offset)
        case .top: return CGPoint(x: c.x + offset, y: c.y - box.height / 2)
        case .bottom: return CGPoint(x: c.x + offset, y: c.y + box.height / 2)
        }
    }

    /// Bézier mit senkrechten Enden; Stärke nach Abstand, damit kurze Kabel nicht ausbeulen
    static func bend(_ start: CGPoint, _ s1: Side, _ end: CGPoint, _ s2: Side?) -> Curve {
        let along = s1.horizontal ? abs(end.x - start.x) : abs(end.y - start.y)
        let across = s1.horizontal ? abs(end.y - start.y) : abs(end.x - start.x)
        let d = max(18, min(90, along * 0.5 + across * 0.12))
        let n1 = s1.normal
        let c1 = CGPoint(x: start.x + n1.dx * d, y: start.y + n1.dy * d)
        let c2: CGPoint
        if let s2 {
            c2 = CGPoint(x: end.x + s2.normal.dx * d, y: end.y + s2.normal.dy * d)
        } else {
            c2 = end
        }
        return Curve(start: start, c1: c1, c2: c2, end: end)
    }

    /// Alle Kabel auf einmal, damit sich Kabel an derselben Seite auffächern
    static func curves(_ pairs: [(from: NodeID, to: NodeID)], position: (NodeID) -> CGPoint) -> [Curve] {
        struct End: Hashable { let node: NodeID; let side: Side }
        let sides = pairs.map { sides(from: position($0.from), to: position($0.to)) }
        // je Seite: (Kabel, ist Start?, Lage des Gegenstücks entlang der Kante)
        var groups: [End: [(index: Int, start: Bool, key: CGFloat)]] = [:]
        for (i, p) in pairs.enumerated() {
            let (s1, s2) = sides[i]
            let a = position(p.from), b = position(p.to)
            groups[End(node: p.from, side: s1), default: []].append((i, true, s1.horizontal ? b.y : b.x))
            groups[End(node: p.to, side: s2), default: []].append((i, false, s2.horizontal ? a.y : a.x))
        }
        var startOffset = [CGFloat](repeating: 0, count: pairs.count)
        var endOffset = startOffset
        for (end, members) in groups where members.count > 1 {
            let edge = end.side.horizontal ? MachineMetrics.box.height : MachineMetrics.box.width
            let spacing = min(10, edge * 0.7 / CGFloat(members.count - 1))
            let sorted = members.sorted { $0.key < $1.key }
            for (k, m) in sorted.enumerated() {
                let off = (CGFloat(k) - CGFloat(members.count - 1) / 2) * spacing
                if m.start { startOffset[m.index] = off } else { endOffset[m.index] = off }
            }
        }
        return pairs.enumerated().map { i, p in
            let (s1, s2) = sides[i]
            return bend(anchor(position(p.from), s1, offset: startOffset[i]), s1,
                        anchor(position(p.to), s2, offset: endOffset[i]), s2)
        }
    }

    /// Kabel beim Ziehen: von der zugewandten Seite zum Mauszeiger
    static func curve(from a: CGPoint, toPoint p: CGPoint) -> Curve {
        let (s1, _) = sides(from: a, to: p, targetSize: .zero)
        return bend(anchor(a, s1), s1, p, nil)
    }
}

/// Buzz-artige Maschinen-Ansicht: Spuren, Effekte und Master als Kästen, frei verkabelt.
struct MachineView: View {
    @Environment(Session.self) private var session
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            MachineToolbar()
            Divider()
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    MachineCanvas(minSize: geo.size) { focused = true }
                }
            }
        }
        .background(Theme.background)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in
            if press.modifiers.contains(.command) { return .ignored }
            switch press.key {
            case .delete, .deleteForward: session.deleteSelection()
            case .escape:
                session.markedNodes = []
                session.select(nil)
            case .space: session.togglePlay()
            default: return .ignored
            }
            return .handled
        }
        .onAppear { focused = true }
    }
}

private struct MachineToolbar: View {
    @Environment(Session.self) private var session

    var body: some View {
        HStack(spacing: 14) {
            Menu {
                NewMachineMenu(at: freePosition)
            } label: {
                Label("Neue Maschine", systemImage: "plus")
            }
            .fixedSize()

            Button {
                withAnimation(.easeInOut(duration: 0.35)) { session.tidyMachines() }
            } label: {
                Label("Aufräumen", systemImage: "square.grid.3x3.topleft.filled")
            }
            .fixedSize()
            .help("Ordnet alle Maschinen nach dem Signalfluss von links nach rechts und rastet sie aufs Raster ein (⌘Z macht es rückgängig)")

            HStack(spacing: 10) {
                Legend(color: BoxStyle(.track(0)).border, text: "Generator = erzeugt Klang")
                Legend(color: BoxStyle(.effect(0)).border, text: "Effekt = bearbeitet Klang")
                Legend(color: Theme.lfo, text: "LFO = bewegt Regler")
            }
            .fixedSize()

            Text("Ziehen = verschieben  ·  ⇧-Ziehen oder Punkt rechts = verbinden  ·  Rechtsklick = Menü  ·  ⌫ = Auswahl löschen  ·  Doppelklick = Pattern")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.panel)
    }

    private var freePosition: Point {
        let n = Double(session.graph.effects.count)
        return Point(560 + (n.truncatingRemainder(dividingBy: 5)) * 30, 420 + (n.truncatingRemainder(dividingBy: 4)) * 30)
    }
}

// MARK: - Arbeitsfläche

struct MachineCanvas: View {
    @Environment(Session.self) private var session
    var minSize: CGSize
    var onInteract: () -> Void = {}

    @State private var pointer = CGPoint(x: 560, y: 420)
    @State private var wire: Wire?
    @State private var moveOrigin: CGPoint?
    @State private var draggedNode: NodeID?
    @State private var press: Press?
    @State private var lastClick: (node: NodeID, time: Date)?
    /// Rahmen-Auswahl: mehrere Maschinen gemeinsam verschieben
    private var group: Set<NodeID> {
        get { session.markedNodes }
        nonmutating set { session.markedNodes = newValue }
    }
    @State private var marquee: CGRect?
    @State private var groupOrigins: [NodeID: CGPoint] = [:]

    struct Press { var node: NodeID; var moved = false }

    struct Wire: Equatable {
        var from: NodeID
        var to: CGPoint
        var target: NodeID?
        var valid: Bool
    }

    var body: some View {
        let graph = session.graph
        let size = canvasSize(graph)
        let connections = session.machineConnections
        let links = modLinks(graph)
        let curves = WireGeometry.curves(connections.map { ($0.from, $0.to) } + links.map { ($0.from, $0.to) }) {
            graph.position(of: $0).cg
        }
        let wireCurves = Array(curves.prefix(connections.count))
        let modCurves = Array(curves.dropFirst(connections.count))

        ZStack(alignment: .topLeading) {
            GridBackground()
                .contentShape(Rectangle())
                // Klick ins Leere hebt die Auswahl auf, Aufziehen wählt alle Maschinen im Rahmen
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(MachineMetrics.space))
                        .onChanged { v in marqueeChanged(v) }
                        .onEnded { _ in marqueeEnded() }
                )

            // Spur-Gruppen: farbiger Rahmen mit Namen hinter ihren Maschinen
            ForEach(session.trackGroups) { g in
                if let frame = groupFrame(g, graph: graph) {
                    MachineGroupFrame(group: g, frame: frame, selected: frameSelected(g))
                        // Rahmen ziehen verschiebt alle Maschinen der Gruppe, Klick wählt sie alle aus
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named(MachineMetrics.space))
                                .onChanged { v in frameDragChanged(g, v, graph: graph) }
                                .onEnded { _ in frameDragEnded(g) }
                        )
                        .contextMenu { GroupContextMenu(group: g, rename: nil) }
                }
            }

            ConnectionLines(graph: graph, connections: connections, curves: wireCurves,
                            modLinks: links, modCurves: modCurves,
                            selection: session.machineSelection, wire: wire)
                .allowsHitTesting(false)

            ForEach(Array(connections.enumerated()), id: \.element.key) { i, c in
                ConnectionHandle(connection: c,
                                 curve: wireCurves[i],
                                 selected: session.machineSelection == .connection(c.from, c.to))
                    .onTapGesture {
                        #if os(macOS)
                        // Umschalt-Klick löst die Verbindung
                        if NSEvent.modifierFlags.contains(.shift) {
                            session.disconnect(c.from, c.to)
                            onInteract()
                            return
                        }
                        #endif
                        session.select(.connection(c.from, c.to))
                        onInteract()
                    }
                    .contextMenu {
                        Button("Verbindung trennen", role: .destructive) { session.disconnect(c.from, c.to) }
                    }
            }

            ForEach(session.machineNodes, id: \.self) { node in
                box(for: node, graph: graph)
                    .position(graph.position(of: node).cg)
            }

            MeterLayer(graph: graph, nodes: session.machineNodes).allowsHitTesting(false)

            if let r = marquee {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.08))
                    .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(.named(MachineMetrics.space))
        .onContinuousHover { phase in
            if case .active(let p) = phase { pointer = p }
        }
        .contextMenu {
            NewMachineMenu(at: Point(pointer.x, pointer.y))
            Divider()
            Button("Aufräumen") { withAnimation(.easeInOut(duration: 0.35)) { session.tidyMachines() } }
        }
    }

    /// Steuerkabel: von jedem LFO zu jeder Maschine, deren Regler er bewegt
    private func modLinks(_ graph: Graph) -> [ModLink] {
        let visible = Set(session.machineNodes)
        var links: [ModLink] = []
        for lfo in graph.lfos {
            var seen = Set<NodeID>()
            for t in lfo.targets where visible.contains(t.node) && seen.insert(t.node).inserted {
                let selected = session.machineSelection == .node(.lfo(lfo.id))
                links.append(ModLink(from: .lfo(lfo.id), to: t.node, highlighted: selected, muted: lfo.muted))
            }
        }
        return links
    }

    private func canvasSize(_ graph: Graph) -> CGSize {
        let positions = session.machineNodes.map { graph.position(of: $0) }
        let maxX = positions.map(\.x).max() ?? 0
        let maxY = positions.map(\.y).max() ?? 0
        return CGSize(width: max(minSize.width, MachineMetrics.minCanvas.width, maxX + 160),
                      height: max(minSize.height, MachineMetrics.minCanvas.height, maxY + 100))
    }

    // MARK: Kasten

    @ViewBuilder
    private func box(for node: NodeID, graph: Graph) -> some View {
        let selected = session.machineSelection == .node(node) || group.contains(node)
        MachineBox(node: node, title: session.displayName(node), subtitle: subtitle(node, graph),
                   selected: selected, dimmed: isDimmed(node),
                   highlight: wire?.target == node ? (wire!.valid ? .green : .red) : nil,
                   portSide: portSide(node, graph: graph, links: modLinks(graph)),
                   onPortDrag: node.canOutput || node.isLFO ? { phase in portDrag(node, phase) } : nil)
            // Eine einzige Geste: Drücken wählt sofort aus, Bewegen verschiebt (⇧ = verbinden),
            // Loslassen ohne Bewegung zählt als Klick (zweimal schnell = im Pattern-Editor öffnen).
            // Getrennte Tap- und Doppeltap-Gesten haben Klicks verzögert oder verschluckt.
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(MachineMetrics.space))
                    .onChanged { v in pressChanged(node, v, graph: graph) }
                    .onEnded { _ in pressEnded(node) }
            )
            .contextMenu { contextMenu(for: node, graph: graph) }
    }

    private func subtitle(_ node: NodeID, _ graph: Graph) -> String {
        switch node {
        case .track(let t):
            return "Spur \(t + 1) · \(session.voices[t].generator.name)"
        case .master:
            return "Ausgang"
        case .effect(let s):
            guard let m = graph.effect(s) else { return "" }
            let p = m.kind.params.first { !m.kind.isMomentary($0) } ?? 0
            let prefix = m.name == m.kind.name ? "" : "\(m.kind.name) · "
            return "\(prefix)\(m.kind.label(p)) \(m.kind.display(p, m.params[p]))"
        case .lfo(let i):
            guard let l = graph.lfo(i) else { return "" }
            let n = l.targets.count
            return "\(l.summary) · \(n == 1 ? "1 Ziel" : "\(n) Ziele")"
        }
    }

    private func isDimmed(_ node: NodeID) -> Bool {
        if case .track(let t) = node { return !session.isAudible(t) }
        if case .effect(let s) = node, let m = session.graph.effect(s) { return m.muted || m.bypassed }
        if case .lfo(let i) = node { return session.graph.lfo(i)?.muted ?? false }
        return false
    }

    @ViewBuilder
    private func contextMenu(for node: NodeID, graph: Graph) -> some View {
        if node.canOutput {
            let targets = graph.nodes.filter { graph.canConnect(node, $0) }
            Menu("Verbinden mit") {
                ForEach(targets, id: \.self) { t in
                    Button(session.displayName(t)) { session.connect(node, t) }
                }
            }
            .disabled(targets.isEmpty)
        }
        switch node {
        case .track(let t):
            Button("Im Pattern-Editor öffnen") {
                session.setCursor(track: t)
                session.patternArea = .tracks
                session.workspace = .pattern
            }
            Button(session.voices[t].muted ? "Stumm aus" : "Stumm") {
                session.setMuted(track: t, !session.voices[t].muted)
            }
            Button(session.voices[t].solo ? "Solo aus" : "Solo") {
                session.setSolo(track: t, !session.voices[t].solo)
            }
            ModulateMenu(node: node, at: Point(graph.position(of: node).x, graph.position(of: node).y + 80))
            Divider()
            Button("Generator löschen", role: .destructive) { session.removeGenerator(track: t) }
        case .effect(let slot):
            let m = graph.effect(slot)
            Button("Effekt-Pattern öffnen") { session.openEffectPattern(slot: slot) }
            Button(m?.muted == true ? "Stumm aus" : "Stumm") { session.setEffectMuted(slot: slot, !(m?.muted ?? false)) }
            Button(m?.bypassed == true ? "Bypass aus" : "Bypass (umgehen)") {
                session.setEffectBypassed(slot: slot, !(m?.bypassed ?? false))
            }
            ModulateMenu(node: node, at: Point(graph.position(of: node).x, graph.position(of: node).y + 80))
            Divider()
            Button("Effekt löschen", role: .destructive) { session.removeEffect(slot: slot) }
        case .master:
            EmptyView()
        case .lfo(let slot):
            let l = graph.lfo(slot)
            Menu("Ziel hinzufügen") { TargetMenu(slot: slot) }
                .disabled((l?.targets.count ?? 0) >= maxLFOTargets)
            Button(l?.muted == true ? "Stumm aus" : "Stumm") { session.setLFOMuted(slot: slot, !(l?.muted ?? false)) }
            Divider()
            Button("LFO löschen", role: .destructive) { session.removeLFO(slot: slot) }
        }
        // Löschen steht immer ganz unten
        if group.count > 1 && group.contains(node) {
            Button("\(group.count) markierte Maschinen löschen", role: .destructive) { session.deleteMachines(group) }
        }
    }

    // MARK: Ziehen

    private var shiftPressed: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.shift)
        #else
        false
        #endif
    }

    // MARK: Gruppen

    /// ganze Auswahl verschieben; keine Maschine rutscht über den linken/oberen Rand
    private func moveGroup(by t: CGSize) {
        let half = MachineMetrics.box
        let minX = groupOrigins.values.map(\.x).min()!, minY = groupOrigins.values.map(\.y).min()!
        let dx = max(half.width / 2 + 4 - minX, t.width)
        let dy = max(half.height / 2 + 4 - minY, t.height)
        for (n, o) in groupOrigins {
            session.moveNode(n, to: Point((o.x + dx).rounded(), (o.y + dy).rounded()))
        }
    }

    private func members(_ g: TrackGroup) -> [NodeID] {
        let visible = Set(session.machineNodes)
        return g.tracks.map { NodeID.track($0) }.filter { visible.contains($0) }
    }

    private func frameSelected(_ g: TrackGroup) -> Bool {
        let m = members(g)
        return !m.isEmpty && Set(m).isSubset(of: group)
    }

    private func frameDragChanged(_ g: TrackGroup, _ v: DragGesture.Value, graph: Graph) {
        let m = members(g)
        guard let first = m.first else { return }
        if groupOrigins.isEmpty {
            if hypot(v.translation.width, v.translation.height) < 3 { return }
            session.beginMove()
            groupOrigins = Dictionary(uniqueKeysWithValues: m.map { ($0, graph.position(of: $0).cg) })
            draggedNode = first
            group = Set(m)
            if session.machineSelection != nil { session.select(nil) }
            onInteract()
        }
        moveGroup(by: v.translation)
    }

    private func frameDragEnded(_ g: TrackGroup) {
        if !groupOrigins.isEmpty, let anchor = draggedNode {
            withAnimation(.easeOut(duration: 0.12)) { session.snapNodes(Array(groupOrigins.keys), anchor: anchor) }
        } else {
            // Klick auf den Rahmen: alle Maschinen der Gruppe auswählen
            group = Set(members(g))
            session.select(nil)
            onInteract()
        }
        groupOrigins = [:]
        draggedNode = nil
    }

    /// Umriss aller Maschinen einer Spur-Gruppe (mit Rand und Platz für den Namen)
    private func groupFrame(_ g: TrackGroup, graph: Graph) -> CGRect? {
        let visible = Set(session.machineNodes)
        let rects = g.tracks.map { NodeID.track($0) }.filter { visible.contains($0) }.map(boxRect)
        guard let first = rects.first else { return nil }
        let r = rects.dropFirst().reduce(first) { $0.union($1) }
        // 10 pt Rand, oben 16 pt mehr für den Namen
        return CGRect(x: r.minX - 10, y: r.minY - 26, width: r.width + 20, height: r.height + 36)
    }

    /// Seite, an der die Ausgangskabel einer Maschine andocken (dort sitzt ihr Anschlusspunkt)
    private func portSide(_ node: NodeID, graph: Graph, links: [ModLink]) -> WireGeometry.Side {
        let targets = session.machineConnections.filter { $0.from == node }.map(\.to) + links.filter { $0.from == node }.map(\.to)
        guard !targets.isEmpty else { return .right }
        let a = graph.position(of: node).cg
        var count: [WireGeometry.Side: Int] = [:]
        for t in targets { count[WireGeometry.sides(from: a, to: graph.position(of: t).cg).0, default: 0] += 1 }
        var best = WireGeometry.Side.right
        for side in [WireGeometry.Side.right, .bottom, .top, .left] where (count[side] ?? 0) > (count[best] ?? 0) {
            best = side
        }
        return best
    }

    // MARK: Rahmen-Auswahl

    private func boxRect(_ node: NodeID) -> CGRect {
        let c = session.graph.position(of: node).cg, b = MachineMetrics.box
        return CGRect(x: c.x - b.width / 2, y: c.y - b.height / 2, width: b.width, height: b.height)
    }

    private func marqueeChanged(_ v: DragGesture.Value) {
        if marquee == nil && hypot(v.translation.width, v.translation.height) < 3 { return }
        let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                       width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
        marquee = r
        group = Set(session.machineNodes.filter { r.intersects(boxRect($0)) })
        if session.machineSelection != nil { session.select(nil) }
    }

    private func marqueeEnded() {
        if marquee == nil {
            group = []
            session.select(nil)
        } else if group.count == 1, let only = group.first {
            group = []
            session.select(.node(only))
        }
        marquee = nil
        onInteract()
    }

    private func pressChanged(_ node: NodeID, _ v: DragGesture.Value, graph: Graph) {
        if press?.node != node {
            press = Press(node: node)
            if (group.count > 1 && group.contains(node)) || shiftPressed {
                // Teil der Rahmen-Auswahl: die Gruppe bleibt, damit sie gemeinsam wandert (⇧: Auswahl ändern)
            } else {
                group = []
                if session.machineSelection != .node(node) { session.select(.node(node)) }
            }
            onInteract()
        }
        let distance = hypot(v.translation.width, v.translation.height)
        if press?.moved == false && distance < 3 { return }
        press?.moved = true
        dragChanged(node, v, graph: graph)
    }

    private func pressEnded(_ node: NodeID) {
        let moved = press?.moved ?? false
        press = nil
        if moved {
            dragEnded()
            lastClick = nil
            return
        }
        if shiftPressed {  // ⇧-Klick: Maschine zur Auswahl hinzunehmen oder herausnehmen
            var marked = group
            if marked.isEmpty, case .node(let current)? = session.machineSelection { marked.insert(current) }
            if marked.contains(node) { marked.remove(node) } else { marked.insert(node) }
            if marked.count == 1, let only = marked.first {
                group = []
                session.select(.node(only))
            } else {
                group = marked
                if session.machineSelection != nil { session.select(nil) }
            }
            lastClick = nil
            return
        }
        if group.count > 1 {  // Klick ohne Bewegung auf eine Maschine der Gruppe: nur noch sie auswählen
            group = []
            session.select(.node(node))
        }
        let now = Date()
        if let last = lastClick, last.node == node, now.timeIntervalSince(last.time) < 0.4 {
            lastClick = nil
            if case .track(let t) = node {
                session.setCursor(track: t)
                session.patternArea = .tracks
                session.workspace = .pattern
            } else if case .effect(let slot) = node {
                session.openEffectPattern(slot: slot)  // wie in Buzz: Doppelklick öffnet das Pattern der Maschine
            }
        } else {
            lastClick = (node, now)
        }
    }

    private func dragChanged(_ node: NodeID, _ v: DragGesture.Value, graph: Graph) {
        if wire == nil && moveOrigin == nil {
            if shiftPressed && (node.canOutput || node.isLFO) {
                wire = Wire(from: node, to: v.location, target: nil, valid: false)
            } else {
                session.beginMove()
                moveOrigin = graph.position(of: node).cg
                draggedNode = node
                groupOrigins = group.count > 1 && group.contains(node)
                    ? Dictionary(uniqueKeysWithValues: group.map { ($0, graph.position(of: $0).cg) }) : [:]
            }
        }
        if wire != nil {
            updateWire(to: v.location)
        } else if !groupOrigins.isEmpty {
            moveGroup(by: v.translation)
        } else if let origin = moveOrigin {
            let half = MachineMetrics.box
            let x = max(half.width / 2 + 4, origin.x + v.translation.width)
            let y = max(half.height / 2 + 4, origin.y + v.translation.height)
            session.moveNode(node, to: Point(x.rounded(), y.rounded()))
        }
    }

    private func dragEnded() {
        if let w = wire, let target = w.target, w.valid {
            if case .lfo(let slot) = w.from {
                // Steuerkabel: der LFO bewegt einen Regler der Maschine (im Inspector änderbar)
                session.modulate(slot: slot, node: target)
                session.select(.node(w.from))
            } else {
                session.connect(w.from, target)
            }
        }
        if !groupOrigins.isEmpty, let anchor = draggedNode {
            withAnimation(.easeOut(duration: 0.12)) { session.snapNodes(Array(groupOrigins.keys), anchor: anchor) }
        } else if moveOrigin != nil, let node = press?.node ?? draggedNode {
            withAnimation(.easeOut(duration: 0.12)) { session.snapNode(node) }
        }
        wire = nil
        moveOrigin = nil
        draggedNode = nil
        groupOrigins = [:]
    }

    private func portDrag(_ node: NodeID, _ phase: PortDragPhase) {
        switch phase {
        case .changed(let location):
            if wire == nil { wire = Wire(from: node, to: location, target: nil, valid: false) }
            updateWire(to: location)
        case .ended:
            dragEnded()
        }
    }

    private func updateWire(to location: CGPoint) {
        guard var w = wire else { return }
        w.to = location
        w.target = hitNode(location, excluding: w.from)
        w.valid = w.target.map { target in
            if case .lfo = w.from { return !session.modParams(for: target).isEmpty }
            return session.canConnect(w.from, target)
        } ?? false
        wire = w
    }

    private func hitNode(_ p: CGPoint, excluding: NodeID) -> NodeID? {
        let g = session.graph
        let s = MachineMetrics.box
        return session.machineNodes.last { node in
            guard node != excluding else { return false }
            let c = g.position(of: node).cg
            return CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height).contains(p)
        }
    }
}

enum PortDragPhase {
    case changed(CGPoint)
    case ended
}

// MARK: - Bausteine

private struct MachineBox: View {
    let node: NodeID
    let title: String
    let subtitle: String
    let selected: Bool
    let dimmed: Bool
    let highlight: Color?
    /// Seite, an der die Ausgangskabel andocken – nur dort sitzt der Anschlusspunkt
    let portSide: WireGeometry.Side
    let onPortDrag: ((PortDragPhase) -> Void)?

    var body: some View {
        let style = BoxStyle(node)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if case .track(let t) = node {
                    MuteSoloButtons(track: t)
                        .padding(.top, -2)
                } else if case .effect(let s) = node {
                    EffectStateButtons(slot: s)
                        .padding(.top, -2)
                } else if case .lfo(let s) = node {
                    LFOMuteButton(slot: s)
                        .padding(.top, -2)
                }
            }
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.top, 7)
        .frame(width: MachineMetrics.box.width, height: MachineMetrics.box.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(style.fill))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(highlight ?? (selected ? Theme.accent : style.border),
                        lineWidth: highlight != nil || selected ? 2 : 1)
        )
        .overlay(alignment: portAlignment) {
            if let onPortDrag {
                Circle()
                    .fill(style.border)
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
                    .frame(width: 11, height: 11)
                    .padding(6)
                    .contentShape(Rectangle())
                    .offset(x: portSide.normal.dx * 11, y: portSide.normal.dy * 11)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(MachineMetrics.space))
                            .onChanged { onPortDrag(.changed($0.location)) }
                            .onEnded { _ in onPortDrag(.ended) }
                    )
                    .help(node.isLFO ? "Auf eine Maschine ziehen – der LFO bewegt dann einen ihrer Regler" : "Ziehen, um zu verbinden")
            }
        }
        .opacity(dimmed ? 0.55 : 1)
        .contentShape(Rectangle())
    }
}

extension MachineBox {
    fileprivate var portAlignment: Alignment {
        switch portSide {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}

/// Rahmen einer Spur-Gruppe hinter ihren Maschinen: Gruppenfarbe, Name oben links
private struct MachineGroupFrame: View {
    let group: TrackGroup
    let frame: CGRect
    var selected = false

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 10)
                .fill(group.swiftColor.opacity(selected ? 0.16 : 0.08))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(group.swiftColor.opacity(selected ? 0.95 : 0.55), lineWidth: selected ? 2 : 1.5))
                .contentShape(RoundedRectangle(cornerRadius: 10))
            // Kopfzeile: Name links, Stumm/Solo der ganzen Gruppe rechts
            HStack(spacing: 4) {
                Label(group.name, systemImage: "folder.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(group.swiftColor)
                    .lineLimit(1)
                Spacer(minLength: 4)
                GroupMuteSolo(group: group)
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
        }
        .frame(width: frame.width, height: frame.height)
        .help("Gruppe „\(group.name)“ – Rahmen ziehen verschiebt alle Maschinen darin, Klick wählt sie aus")
        .offset(x: frame.minX, y: frame.minY)
    }
}

/// Einträge für „Neue Maschine“: Generatoren (Klangquellen, je eine Spur) und Effekte getrennt
struct NewMachineMenu: View {
    @Environment(Session.self) private var session
    let at: Point

    var body: some View {
        let free = session.freeTrack
        Section(free == nil ? "Generator – alle \(maxTracks) Spuren belegt (erst einen löschen)"
                            : "Generator – erzeugt Klang (eigene Spur im Tracker)") {
            ForEach(Generator.allCases) { g in
                Button {
                    session.addGenerator(g, at: at)
                } label: {
                    Text("\(g.name) – \(g.summary)")
                }
                .disabled(free == nil)
            }
        }
        Section("Kit – mehrere Drum-Spuren mit Startgroove als Gruppe") {
            ForEach(DrumKit.all) { kit in
                Button("\(kit.name) – \(kit.style), ca. \(kit.bpm) BPM (\(kit.parts.count) Spuren)") {
                    session.addKit(kit, at: at)
                }
                .disabled(free == nil)
            }
        }
        Section(session.graph.freeSlot == nil ? "Effekt – alle Plätze belegt" : "Effekt – bearbeitet Klang, der hineinläuft") {
            ForEach(MachineKind.allCases) { kind in
                Button("\(kind.name) – \(kind.summary)") { session.addEffect(kind, at: at) }
                    .disabled(session.graph.freeSlot == nil)
            }
        }
        Section("Modulator – bewegt Regler anderer Maschinen") {
            Button("LFO – schwingt langsam und dreht automatisch an Reglern (Wah, Tremolo, Zufall)") {
                session.addLFO(at: at)
            }
            .disabled(session.graph.freeLFOSlot == nil)
        }
    }
}

/// „Mit LFO bewegen“: neuer LFO direkt auf einem Regler dieser Maschine – oder ein vorhandener
private struct ModulateMenu: View {
    @Environment(Session.self) private var session
    let node: NodeID
    let at: Point

    var body: some View {
        Menu("Mit LFO bewegen") {
            ForEach(session.graph.lfos) { lfo in
                Menu(lfo.name) {
                    ForEach(session.modParams(for: node)) { p in
                        Button(p.label) {
                            session.addLFOTarget(slot: lfo.id, LFOTarget(node: node, space: p.space, param: p.param))
                            session.select(.node(.lfo(lfo.id)))
                        }
                    }
                }
                .disabled(lfo.targets.count >= maxLFOTargets)
            }
            Menu("Neuer LFO") {
                ForEach(session.modParams(for: node)) { p in
                    Button(p.label) {
                        if case .lfo(let slot)? = session.addLFO(at: at) {
                            session.addLFOTarget(slot: slot, LFOTarget(node: node, space: p.space, param: p.param))
                        }
                    }
                }
            }
            .disabled(session.graph.freeLFOSlot == nil)
        }
    }
}

private struct Legend: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

/// M = stumm (Ausgang still), B = Bypass (Signal läuft unbearbeitet durch)
struct EffectStateButtons: View {
    @Environment(Session.self) private var session
    let slot: Int
    var large = false

    var body: some View {
        let m = session.graph.effect(slot)
        HStack(spacing: large ? 4 : 3) {
            StateButton(label: large ? "Stumm" : "M", on: m?.muted ?? false, color: .orange, large: large,
                        help: "Stumm – der Effekt gibt nichts mehr aus") {
                session.setEffectMuted(slot: slot, !(m?.muted ?? false))
            }
            StateButton(label: large ? "Bypass" : "B", on: m?.bypassed ?? false, color: .cyan, large: large,
                        help: "Bypass – das Signal läuft unbearbeitet durch, als wäre der Effekt nicht da") {
                session.setEffectBypassed(slot: slot, !(m?.bypassed ?? false))
            }
        }
    }
}

private struct StateButton: View {
    let label: String
    let on: Bool
    let color: Color
    let large: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: large ? 11 : 9, weight: .bold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, large ? 8 : 0)
                .frame(minWidth: large ? 0 : 16, minHeight: large ? 20 : 14)
                .foregroundStyle(on ? Color.black : Color.secondary)
                .background(on ? color : Color.white.opacity(large ? 0.1 : 0.12))
                .clipShape(RoundedRectangle(cornerRadius: large ? 4 : 3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct BoxStyle {
    let fill: Color
    let border: Color

    init(_ node: NodeID) {
        switch node {
        case .track:
            fill = Theme.generatorFill
            border = Theme.generator
        case .effect:
            fill = Theme.effectFill
            border = Theme.effect
        case .master:
            fill = Color(red: 0.22, green: 0.22, blue: 0.24)
            border = Color(red: 0.75, green: 0.75, blue: 0.78)
        case .lfo:
            fill = Color(red: 0.20, green: 0.14, blue: 0.31)
            border = Theme.lfo
        }
    }
}

private struct GridBackground: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.background))
            let step: CGFloat = 24
            var dots = Path()
            var y: CGFloat = step
            while y < size.height {
                var x: CGFloat = step
                while x < size.width {
                    dots.addRect(CGRect(x: x, y: y, width: 1, height: 1))
                    x += step
                }
                y += step
            }
            ctx.fill(dots, with: .color(Color.white.opacity(0.08)))
        }
    }
}

struct ModLink: Hashable {
    let from: NodeID
    let to: NodeID
    let highlighted: Bool
    let muted: Bool
}

private struct ConnectionLines: View {
    let graph: Graph
    let connections: [Connection]
    let curves: [WireGeometry.Curve]
    let modLinks: [ModLink]
    let modCurves: [WireGeometry.Curve]
    let selection: MachineSelection?
    let wire: MachineCanvas.Wire?

    var body: some View {
        Canvas { ctx, _ in
            for (link, curve) in zip(modLinks, modCurves) {
                let path = curve.path
                ctx.stroke(path, with: .color(Theme.lfo.opacity(link.muted ? 0.25 : (link.highlighted ? 0.95 : 0.55))),
                           style: StrokeStyle(lineWidth: link.highlighted ? 2 : 1.3, dash: [3, 4]))
            }
            for (c, curve) in zip(connections, curves) {
                let path = curve.path
                let selected = selection == .connection(c.from, c.to)
                let strength = Double(min(c.gain, 1))
                ctx.stroke(path,
                           with: .color(selected ? Theme.accent : Color.white.opacity(0.15 + 0.45 * strength)),
                           lineWidth: selected ? 2.5 : 1 + CGFloat(strength))
            }
            if let wire {
                let path = WireGeometry.curve(from: graph.position(of: wire.from).cg, toPoint: wire.to).path
                let idle: Color = wire.from.isLFO ? Theme.lfo : Theme.accent
                let color: Color = wire.target == nil ? idle : (wire.valid ? .green : .red)
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
    }
}

private struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Pfeil in der Mitte einer Verbindung – anklicken zum Auswählen (wie in Buzz).
private struct ConnectionHandle: View {
    let connection: Connection
    let curve: WireGeometry.Curve
    let selected: Bool

    var body: some View {
        let mid = curve.mid
        let angle = curve.midAngle
        Triangle()
            .fill(selected ? Theme.accent : Color.white.opacity(0.4 + 0.45 * Double(min(connection.gain, 1))))
            .frame(width: 13, height: 12)
            .rotationEffect(.radians(angle))
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .help(String(format: "%.0f %% – klicken zum Einstellen, ⇧-Klick trennt", connection.gain * 100))
            .position(mid)
    }
}

/// Pegelanzeige unten in jedem Kasten.
private struct MeterLayer: View {
    @Environment(Session.self) private var session
    let graph: Graph
    let nodes: [NodeID]

    var body: some View {
        // Werte hier lesen (nicht im Canvas), damit die Beobachtung greift
        let peaks = session.live.peaks
        let fxActive = session.live.effectActive
        let lfoValues = session.live.lfoValues
        Group {
            Canvas { ctx, _ in
                let s = MachineMetrics.box
                for node in nodes {
                    let c = graph.position(of: node).cg
                    let x = c.x - s.width / 2 + 10, y = c.y + s.height / 2 - 9
                    let w = s.width - 20
                    ctx.fill(Path(CGRect(x: x, y: y, width: w, height: 3)), with: .color(Color.black.opacity(0.35)))
                    if case .lfo(let i) = node {
                        // LFO: Balken von der Mitte aus nach links/rechts = aktueller Ausgang
                        let v = CGFloat(lfoValues[i])
                        let half = w / 2
                        let rect = v >= 0 ? CGRect(x: x + half, y: y, width: half * v, height: 3)
                                          : CGRect(x: x + half + half * v, y: y, width: -half * v, height: 3)
                        ctx.fill(Path(rect), with: .color(Theme.lfo))
                        ctx.fill(Path(CGRect(x: x + half - 0.5, y: y - 1, width: 1, height: 5)), with: .color(Color.white.opacity(0.4)))
                        continue
                    }
                    if case .effect(let slot) = node, fxActive[slot] {
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x + s.width / 2 - 14, y: c.y - s.height / 2 + 7,
                                                        width: 7, height: 7)),
                                 with: .color(Theme.accent))
                    }
                    let peak = CGFloat(min(peaks[Int(node.coreIndex)], 1))
                    guard peak > 0.001 else { continue }
                    let color: Color = peak > 0.95 ? .red : (peak > 0.7 ? .yellow : .green)
                    ctx.fill(Path(CGRect(x: x, y: y, width: w * peak, height: 3)), with: .color(color))
                }
            }
        }
    }
}
