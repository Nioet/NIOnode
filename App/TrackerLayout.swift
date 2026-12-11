import MusikEngine
import SwiftUI
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Die Spalten einer Spur im Tracker: `C0 +7 50 3 +2`
enum TrackerField: Int, CaseIterable {
    case velocity, pitch, probability, ratchet, offset, glitch

    /// Zeichenposition innerhalb der Spur-Spalte
    var charOffset: Int { [0, 3, 7, 10, 12, 15][rawValue] }
    var width: Int { [2, 3, 2, 1, 2, 1][rawValue] }
    var maxDigits: Int { [2, 2, 2, 1, 1, 1][rawValue] }
    var isHex: Bool { self == .velocity }
    var isSigned: Bool { self == .pitch || self == .offset }

    var name: String {
        switch self {
        case .velocity: "Velocity (hex 01–FF)"
        case .pitch: "Tonhöhe / Note"
        case .probability: "Wahrscheinlichkeit (1–99 %)"
        case .ratchet: "Ratchet (2–8)"
        case .offset: "Micro-Timing (−9…+9)"
        case .glitch: "Glitch: 1 Stutter · 2 Körner · 3 Rückwärts · 4 Bremse"
        }
    }

    var color: Color {
        switch self {
        case .velocity: Theme.velocity
        case .pitch: Theme.pitch
        case .probability: Theme.probability
        case .ratchet: Theme.ratchet
        case .offset: Theme.offset
        case .glitch: Theme.glitch
        }
    }

    func value(of c: Cell) -> Int {
        switch self {
        case .velocity: c.velocity
        case .pitch: c.pitch
        case .probability: c.probability
        case .ratchet: c.ratchet
        case .offset: c.offset
        case .glitch: c.glitch
        }
    }

    func apply(_ v: Int, to c: inout Cell) {
        switch self {
        case .velocity: c.velocity = v
        case .pitch: c.pitch = v
        case .probability: c.probability = v
        case .ratchet: c.ratchet = max(1, v)
        case .offset: c.offset = v
        case .glitch: c.glitch = v.clamped(to: Cell.glitchRange)
        }
    }

    func clear(_ c: inout Cell) {
        apply(self == .ratchet ? 1 : 0, to: &c)
    }

    /// Anzeige; nur Punkte bedeutet "Standardwert". `melodic`: Tonhöhe als Notenname (Bass-Synth).
    func text(for c: Cell, melodic: Bool = false) -> String {
        switch self {
        case .pitch where melodic: c.hasTrigger || c.pitch != 0 ? Note.name(pitch: c.pitch) : "···"
        case .velocity: c.velocity == 0 ? "··" : String(format: "%02X", c.velocity)
        case .pitch: c.pitch == 0 ? "···" : String(format: "%+3d", c.pitch)
        case .probability: c.probability == 0 ? "··" : String(format: "%02d", c.probability)
        case .ratchet: c.ratchet <= 1 ? "·" : "\(c.ratchet)"
        case .offset: c.offset == 0 ? "··" : String(format: "%+d", c.offset)
        case .glitch: StepGlitch(rawValue: c.glitch)?.letter ?? "·"
        }
    }
}

/// Maße des Tracker-Rasters. Alles in Zeichenbreiten der Monospace-Schrift.
enum TrackerMetrics {
    static let charWidth: CGFloat = {
        #if canImport(AppKit)
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        #else
        let font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        #endif
        return ceil(("0" as NSString).size(withAttributes: [.font: font]).width)
    }()

    static let rowHeight: CGFloat = 17
    static let trackChars = 16
    static let gapChars = 2
    static var rowNumberWidth: CGFloat { charWidth * 2 + 14 }
    static var trackWidth: CGFloat { charWidth * CGFloat(trackChars + gapChars) }
    static var columnWidth: CGFloat { charWidth * CGFloat(trackChars) + 6 }
    /// Breite für `columns` sichtbare Spuren (Standard: alle)
    static var totalWidth: CGFloat { trackX(maxTracks) }
    static func totalWidth(columns: Int) -> CGFloat { trackX(columns) }
    static var totalHeight: CGFloat { rowHeight * CGFloat(maxRows) }

    /// Alle x-Positionen zählen Spalten (sichtbare Spuren), nicht Spurnummern
    static func trackX(_ column: Int) -> CGFloat { rowNumberWidth + CGFloat(column) * trackWidth }
    static func textX(_ track: Int) -> CGFloat { trackX(track) + 3 }
    static func fieldX(_ track: Int, _ field: TrackerField) -> CGFloat {
        textX(track) + CGFloat(field.charOffset) * charWidth
    }
    static func rowY(_ row: Int) -> CGFloat { CGFloat(row) * rowHeight }

    /// Platz (Spalte) unter einer x-Position
    static func slotIndex(atX x: CGFloat, count: Int) -> Int? {
        guard x >= rowNumberWidth else { return nil }
        let column = Int((x - rowNumberWidth) / trackWidth)
        return column >= 0 && column < count ? column : nil
    }

    /// Trefferprüfung für Mausklicks; liefert die Spurnummer der getroffenen Spalte (nil bei zugeklappter Gruppe).
    static func hit(_ p: CGPoint, slots: [Session.SongRow]) -> (track: Int, row: Int, field: TrackerField)? {
        guard let column = slotIndex(atX: p.x, count: slots.count), let track = slots[column].lane else { return nil }
        let row = Int(p.y / rowHeight)
        guard row >= 0, row < maxRows else { return nil }
        let char = Int((p.x - textX(column)) / charWidth)
        let field = TrackerField.allCases.last { $0.charOffset <= char } ?? .velocity
        return (track, row, field)
    }
}
