import Foundation

/// Werkzeuge, die Patterns erzeugen und verändern.
public enum Generators {
    /// Euklidischer Rhythmus: `hits` Schläge möglichst gleichmäßig auf `steps` verteilt.
    public static func euclid(hits: Int, steps: Int, rotate: Int = 0) -> [Bool] {
        guard steps > 0 else { return [] }
        let k = hits.clamped(to: 0...steps)
        let base = (0..<steps).map { ($0 * k) % steps < k }
        let r = ((rotate % steps) + steps) % steps
        guard r > 0 else { return base }
        return Array(base[(steps - r)...] + base[..<(steps - r)])
    }

    /// Ersetzt die Trigger der Spur durch einen euklidischen Rhythmus über die Spurlänge.
    public static func applyEuclid(_ pattern: inout TrackPattern, hits: Int, rotate: Int, velocity: Int = 0xC0) {
        let steps = euclid(hits: hits, steps: pattern.length, rotate: rotate)
        for (row, on) in steps.enumerated() {
            pattern.cells[row] = on ? Cell(velocity: velocity) : .empty
        }
    }

    /// Verändert ein TrackPattern zufällig. `amount` 0...1 bestimmt, wie stark.
    public static func mutate<R: RandomNumberGenerator>(_ pattern: inout TrackPattern, amount: Float, using rng: inout R) {
        let a = Double(amount.clamped(to: 0...1))
        guard a > 0 else { return }
        func roll(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &rng) < p }

        let n = pattern.length
        let density = Double(pattern.cells.prefix(n).filter(\.hasTrigger).count) / Double(n)

        for row in 0..<n {
            var c = pattern.cells[row]
            if roll(a * 0.25) {
                if c.hasTrigger {
                    if density > 0.15 || roll(0.3) { c = .empty }
                } else if density < 0.7 {
                    c.velocity = Int.random(in: 0x50...0xFF, using: &rng)
                }
            }
            if c.hasTrigger {
                if roll(a * 0.2) { c.ratchet = roll(0.5) ? 1 : [2, 2, 3, 3, 4, 6, 8].randomElement(using: &rng)! }
                if roll(a * 0.2) { c.probability = roll(0.5) ? 0 : Int.random(in: 25...90, using: &rng) }
                if roll(a * 0.15) { c.offset = roll(0.5) ? 0 : Int.random(in: -5...5, using: &rng) }
                if roll(a * 0.15) { c.pitch = [-12, -7, -5, -2, 0, 0, 3, 5, 7, 12].randomElement(using: &rng)! }
                if roll(a * 0.2) { c.velocity = (c.velocity + Int.random(in: -48...48, using: &rng)).clamped(to: 0x30...0xFF) }
            }
            pattern.cells[row] = c.sanitized()
        }

        if roll(a * 0.1) {
            let shift = roll(0.5) ? 1 : n - 1
            let active = Array(pattern.cells[0..<n])
            for row in 0..<n { pattern.cells[(row + shift) % n] = active[row] }
        }
    }

    /// Füllt die Spur zufällig neu.
    public static func randomize<R: RandomNumberGenerator>(_ pattern: inout TrackPattern, density: Float, using rng: inout R) {
        func roll(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &rng) < p }
        let d = Double(density.clamped(to: 0...1))
        for row in 0..<maxRows {
            guard row < pattern.length, roll(d) else {
                pattern.cells[row] = .empty
                continue
            }
            var c = Cell(velocity: Int.random(in: 0x50...0xFF, using: &rng))
            if roll(0.2) { c.ratchet = [2, 3, 4].randomElement(using: &rng)! }
            if roll(0.25) { c.probability = Int.random(in: 30...85, using: &rng) }
            if roll(0.15) { c.offset = Int.random(in: -4...4, using: &rng) }
            if roll(0.2) { c.pitch = [-12, -5, 3, 7, 12].randomElement(using: &rng)! }
            pattern.cells[row] = c
        }
    }
}
