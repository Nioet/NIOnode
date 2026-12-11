import DSPCore
import Foundation

public let maxEffectPatterns = Int(MK_MAX_EFFECT_PATTERNS)

/// Ein Effekt-Pattern: je Regler der Maschine eine Reihe von Schritten. Ein gesetzter Schritt stellt den
/// Regler am Anfang der Row auf diesen Wert; ein leerer Schritt lässt ihn, wo er ist.
public struct EffectPattern: Codable, Equatable, Hashable, Sendable {
    public static let paramCount = Int(MK_MAX_MACHINE_PARAMS)

    public var length: Int
    /// [Regler][Row], nil = leer
    public private(set) var steps: [[Float?]]

    public init(length: Int = 16) {
        self.length = length.clamped(to: 1...maxRows)
        self.steps = Array(repeating: Array(repeating: nil, count: maxRows), count: Self.paramCount)
    }

    public subscript(param: Int, row: Int) -> Float? {
        get { steps[param][row] }
        set { steps[param][row] = newValue.map { $0.clamped(to: 0...1) } }
    }

    public func isEmpty(param: Int) -> Bool { steps[param].prefix(length).allSatisfy { $0 == nil } }
    public var isEmpty: Bool { (0..<Self.paramCount).allSatisfy(isEmpty(param:)) }

    public mutating func clear(param: Int) {
        steps[param] = Array(repeating: nil, count: maxRows)
    }

    /// Für den Kern: Regler-major, -1 = leer
    var coreValues: [Float] { steps.flatMap { $0.map { $0 ?? -1 } } }

    // Kompakt speichern: je Regler nur bis zum letzten gesetzten Schritt
    enum CodingKeys: String, CodingKey { case length, steps }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(length: try c.decodeIfPresent(Int.self, forKey: .length) ?? 16)
        let given = try c.decodeIfPresent([[Float?]].self, forKey: .steps) ?? []
        for (p, lane) in given.prefix(Self.paramCount).enumerated() {
            for (r, v) in lane.prefix(maxRows).enumerated() { self[p, r] = v }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(length, forKey: .length)
        let trimmed = steps.map { lane -> [Float?] in
            guard let last = lane.lastIndex(where: { $0 != nil }) else { return [] }
            return Array(lane[...last])
        }
        try c.encode(trimmed, forKey: .steps)
    }
}

extension Array {
    /// nil statt Absturz bei ungültigem Index
    public subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
