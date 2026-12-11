import Foundation

/// „Aufräumen“ der Maschinen-Ansicht: Signalfluss von links nach rechts in Spalten,
/// jede Maschine auf Höhe ihrer Quellen, alles auf dem Raster. LFOs in einer Reihe darunter.
public struct MachineLayout: Sendable {
    /// Rasterweite (Punkteraster der Arbeitsfläche)
    public var grid: Double = 24
    /// Abstand der Spalten (Kastenmitte zu Kastenmitte)
    public var columnStep: Double = 192
    /// Abstand der Zeilen
    public var rowStep: Double = 72
    /// Mitte der ersten Spalte / Zeile
    public var origin = Point(96, 72)

    public init() {}

    public func snap(_ v: Double) -> Double { (v / grid).rounded() * grid }
    public func snap(_ p: Point) -> Point { Point(snap(p.x), snap(p.y)) }

    /// Neue Positionen für `nodes` (Reihenfolge innerhalb einer Spalte folgt der bisherigen Anordnung)
    /// `order`: Reihenfolge der Generatoren in der ersten Spalte (z. B. Spur-Reihenfolge, Gruppen beisammen);
    /// `block`: Gruppe je Generator – wechselt sie, bleibt eine Rasterweite mehr Platz für den Gruppenrahmen.
    public func arrange(_ graph: Graph, nodes: [NodeID], order: [NodeID: Int] = [:],
                        block: [NodeID: UUID] = [:]) -> [NodeID: Point] {
        let audio = nodes.filter { !$0.isLFO }
        let set = Set(audio)
        let links = graph.connections.filter { set.contains($0.from) && set.contains($0.to) }
        var inputs: [NodeID: [NodeID]] = [:]
        for c in links { inputs[c.to, default: []].append(c.from) }

        // Spalte = längster Weg von einer Quelle (Graph ist kreisfrei; Begrenzung schützt trotzdem)
        var column: [NodeID: Int] = [:]
        func depth(_ n: NodeID, _ guardCount: Int = 0) -> Int {
            if let d = column[n] { return d }
            guard guardCount < 64 else { return 0 }
            let ins = inputs[n] ?? []
            let d: Int
            if ins.isEmpty {
                if case .track = n { d = 0 } else { d = 1 }  // lose Effekte nicht zu den Generatoren
            } else {
                d = ins.map { depth($0, guardCount + 1) }.max()! + 1
            }
            column[n] = d
            return d
        }
        for n in audio { _ = depth(n) }
        let lastAudio = audio.filter { $0 != .master }.compactMap { column[$0] }.max() ?? 0
        if set.contains(.master) { column[.master] = max(lastAudio + 1, column[.master] ?? 0) }

        var result: [NodeID: Point] = [:]
        let columns = (column.values.max() ?? -1) + 1
        for col in 0..<max(0, columns) {
            let members = audio.filter { column[$0] == col }
            guard !members.isEmpty else { continue }
            // Wunschhöhe: Mitte der Quellen (schon platziert), sonst bisherige Höhe
            func desired(_ n: NodeID) -> Double {
                let placed = (inputs[n] ?? []).compactMap { result[$0]?.y }
                return placed.isEmpty ? graph.position(of: n).y : placed.reduce(0, +) / Double(placed.count)
            }
            let ordered = members.map { ($0, desired($0), graph.position(of: $0).y) }
                .sorted { ($1.1, $1.2) > ($0.1, $0.2) }
            let x = origin.x + Double(col) * columnStep
            var next = origin.y
            if col == 0 {
                let firstColumn = order.isEmpty ? ordered.map(\.0)
                    : ordered.map(\.0).sorted { (order[$0] ?? .max) < (order[$1] ?? .max) }
                for (i, n) in firstColumn.enumerated() {
                    if i > 0, block[n] != block[firstColumn[i - 1]] { next += grid }
                    result[n] = Point(x, next)
                    next += rowStep
                }
            } else {
                // Kabel, die an dieser Spalte vorbeilaufen, frei lassen (sonst liegen Kästen auf ihnen)
                let passing = links.filter { (column[$0.from] ?? 0) < col && (column[$0.to] ?? 0) > col }
                    .compactMap { result[$0.from]?.y }
                let clear = rowStep / 2
                let band: ClosedRange<Double>? = passing.isEmpty ? nil
                    : (passing.min()! - clear)...(passing.max()! + clear)
                var taken: [Double] = []
                func free(_ y: Double) -> Bool {
                    y >= origin.y && !(band?.contains(y) ?? false) && taken.allSatisfy { abs($0 - y) >= rowStep }
                }
                for (n, want, _) in ordered {
                    let start = snap(want)
                    var y = start
                    for k in 0..<400 {
                        let step = Double((k + 1) / 2) * grid * (k % 2 == 1 ? 1 : -1)
                        if free(start + step) { y = start + step; break }
                    }
                    taken.append(y)
                    result[n] = Point(x, y)
                }
            }
        }

        // LFOs: eine Reihe unter allem, jeweils unter der Spalte ihres ersten Ziels
        let lfos = nodes.filter(\.isLFO)
        if !lfos.isEmpty {
            let bottom = (result.values.map(\.y).max() ?? origin.y - rowStep) + rowStep * 1.5
            let y = snap(bottom)
            var used = Set<Int>()
            let wanted = lfos.map { node -> (NodeID, Int) in
                guard case .lfo(let slot) = node, let lfo = graph.lfo(slot),
                      let target = lfo.targets.first(where: { result[$0.node] != nil })?.node,
                      let p = result[target] else { return (node, 0) }
                return (node, Int(((p.x - origin.x) / columnStep).rounded()))
            }
            .sorted { ($0.1, graph.position(of: $0.0).x) < ($1.1, graph.position(of: $1.0).x) }
            for (node, col) in wanted {
                var c = max(0, col)
                while used.contains(c) { c += 1 }
                used.insert(c)
                result[node] = Point(origin.x + Double(c) * columnStep, y)
            }
        }
        return result
    }
}
