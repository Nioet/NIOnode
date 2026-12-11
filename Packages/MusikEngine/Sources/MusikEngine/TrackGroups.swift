import Foundation

/// Gruppe von Spuren (wie ein Track-Stapel in Logic): steht zusammen, lässt sich zuklappen,
/// gemeinsam stumm/solo schalten und als Ganzes verschieben.
public struct TrackGroup: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// Index in `TrackGroup.palette`
    public var color: Int
    public var collapsed: Bool
    /// Mitglieder (Reihenfolge ergibt sich aus der Spur-Reihenfolge des Projekts)
    public var tracks: [Int]

    public init(id: UUID = UUID(), name: String = "Gruppe", color: Int = 0, collapsed: Bool = false, tracks: [Int] = []) {
        self.id = id
        self.name = name
        self.color = color
        self.collapsed = collapsed
        self.tracks = tracks
    }

    /// Farben als RGB 0…1 (die App macht daraus SwiftUI-Farben)
    public static let palette: [(name: String, r: Double, g: Double, b: Double)] = [
        ("Grün", 0.42, 0.80, 0.50),
        ("Türkis", 0.32, 0.78, 0.82),
        ("Blau", 0.40, 0.58, 0.95),
        ("Violett", 0.70, 0.52, 0.98),
        ("Pink", 0.95, 0.50, 0.75),
        ("Rot", 0.95, 0.42, 0.40),
        ("Orange", 0.97, 0.62, 0.30),
        ("Gelb", 0.95, 0.84, 0.35),
    ]
}

/// Reihenfolge der Spuren und Gruppen: reine Funktionen, damit Session und Tests dieselbe Logik nutzen.
public enum TrackOrdering {
    /// Gültige Reihenfolge: jede Spur genau einmal
    public static func normalized(_ order: [Int]) -> [Int] {
        var seen = Set<Int>()
        var out = order.filter { (0..<maxTracks).contains($0) && seen.insert($0).inserted }
        out += (0..<maxTracks).filter { !seen.contains($0) }
        return out
    }

    /// Gruppen bereinigen: jede Spur in höchstens einer Gruppe, nur gültige Spuren, keine leeren Gruppen
    public static func cleaned(_ groups: [TrackGroup]) -> [TrackGroup] {
        var used = Set<Int>()
        return groups.compactMap { g in
            var g = g
            g.tracks = g.tracks.filter { (0..<maxTracks).contains($0) && used.insert($0).inserted }
            return g.tracks.isEmpty ? nil : g
        }
    }

    /// Mitglieder einer Gruppe stehen zusammen – an der Stelle ihres ersten Mitglieds
    public static func grouped(_ order: [Int], _ groups: [TrackGroup]) -> [Int] {
        let order = normalized(order)
        var groupOf: [Int: Int] = [:]
        for (gi, g) in groups.enumerated() { for t in g.tracks { groupOf[t] = gi } }
        var emitted = Set<Int>()
        var out: [Int] = []
        for t in order where !emitted.contains(t) {
            if let gi = groupOf[t] {
                for m in order where groupOf[m] == gi && emitted.insert(m).inserted { out.append(m) }
            } else {
                emitted.insert(t)
                out.append(t)
            }
        }
        return out
    }
}
