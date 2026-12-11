import SwiftUI

enum Theme {
    static let background = Color(red: 0.065, green: 0.065, blue: 0.075)
    static let panel = Color(red: 0.10, green: 0.10, blue: 0.115)
    static let column = Color(red: 0.105, green: 0.105, blue: 0.12)
    static let beatRow = Color(red: 0.14, green: 0.14, blue: 0.16)
    static let barRow = Color(red: 0.175, green: 0.175, blue: 0.20)
    static let dot = Color.white.opacity(0.2)
    static let rowNumber = Color.white.opacity(0.35)
    static let accent = Color(red: 1.0, green: 0.52, blue: 0.2)
    static let playhead = Color.white.opacity(0.13)

    static let velocity = Color(red: 1.0, green: 0.74, blue: 0.28)
    static let pitch = Color(red: 0.38, green: 0.85, blue: 0.95)
    static let probability = Color(red: 0.52, green: 0.9, blue: 0.52)
    static let ratchet = Color(red: 0.95, green: 0.48, blue: 0.86)
    static let offset = Color(red: 0.58, green: 0.62, blue: 1.0)
    static let glitch = Color(red: 1.0, green: 0.36, blue: 0.36)

    /// Loop-Bereich im Arrangement (gelb wie der Cycle in Logic)
    /// Effekt-Maschinen (wie ihre Kästen in der Maschinen-Ansicht)
    static let effect = Color(red: 0.85, green: 0.45, blue: 0.3)
    /// Modulatoren (LFO): Kästen, Steuerkabel, bewegte Regler
    /// Sprach-Generator
    static let speech = Color(red: 0.98, green: 0.62, blue: 0.78)
    static let brass = Color(red: 0.96, green: 0.76, blue: 0.32)
    static let lfo = Color(red: 0.70, green: 0.52, blue: 0.98)
    static let cycle = Color(red: 0.96, green: 0.78, blue: 0.26)

    /// Maschinenfarben (Kästen in der Maschinen-Ansicht) – gelten auch für Song und Pattern:
    /// Generatoren blau, Effekte rostrot. Kräftige Farbe nur als Rand/Streifen, Flächen dunkel.
    static let generator = Color(red: 0.35, green: 0.55, blue: 0.85)
    static let generatorFill = Color(red: 0.13, green: 0.19, blue: 0.30)
    /// Gruppen: Tönung über Kopf und Mitglieder (Spurköpfe und Bahnen)
    static let groupHeaderTint = 0.16
    static let groupTint = 0.08
    static let effectFill = Color(red: 0.28, green: 0.15, blue: 0.11)

    static let mono = Font.system(size: 12, design: .monospaced)
    static let monoSmall = Font.system(size: 10, design: .monospaced)
}
