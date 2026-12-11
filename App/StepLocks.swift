import MusikEngine
import SwiftUI

/// Schritt-Werte: Im Schritt-Modus schreiben die Klangregler einen Wert nur für die Zeile unter dem Cursor.
extension Session {
    /// Zeile, die die Regler gerade bearbeiten – nil = normaler Modus (Regler ändern die Spur)
    var stepRow: Int? { stepEditing ? cursorRow : nil }

    /// Binding eines Generator-Parameters: im Schritt-Modus Schritt-Wert (sonst Grundwert), sonst Grundwert.
    func lockable(track: Int, param: Int, get: @escaping () -> Float, set: @escaping (Float) -> Void) -> Binding<Float> {
        Binding(
            get: {
                if let row = self.stepRow, let v = self.patterns[track].cells[row].lock(param) { return v }
                return get()
            },
            set: { value in
                if let row = self.stepRow {
                    self.setLock(track: track, row: row, param: param, value)
                } else {
                    set(value)
                }
            }
        )
    }

    func lockState(track: Int, param: Int) -> ParamSlider.LockState? {
        guard let row = stepRow else { return nil }
        return patterns[track].cells[row].lock(param) == nil ? .free : .locked
    }

    func clearLockAction(track: Int, param: Int) -> () -> Void {
        { if let row = self.stepRow { self.clearLock(track: track, row: row, param: param) } }
    }
}

/// Leiste über den Klangreglern: Schritt-Modus an/aus, welche Zeile, wie viele Werte.
struct StepEditBar: View {
    @Environment(Session.self) private var session
    let track: Int

    var body: some View {
        let row = session.cursorRow
        let cell = session.patterns[track].cells[row]
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle(isOn: Binding(get: { session.stepEditing }, set: { session.stepEditing = $0 })) {
                    Label("Schritt-Werte", systemImage: "slider.horizontal.below.square.filled.and.square")
                }
                .toggleStyle(.button)
                .tint(Theme.accent)
                .help("An: Die Klangregler stellen nur den Schlag in der Zeile unter dem Cursor ein (wie Parameter-Locks). Aus: Die Regler stellen die ganze Spur ein.")
                if session.stepEditing {
                    Text("Zeile \(String(format: "%02d", row))")
                        .font(Theme.mono)
                    Text(cell.locks.isEmpty ? "– noch keine" : "· \(cell.locks.count) von \(Cell.maxLocks)")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Löschen") { session.clearLocks(track: track, row: row) }
                        .disabled(cell.locks.isEmpty)
                        .help("Alle Schritt-Werte dieser Zeile entfernen")
                } else {
                    Spacer()
                }
            }
            if session.stepEditing {
                Text(cell.hasTrigger
                     ? "Regler bewegen = Wert nur für diesen Schlag (orange). Höchstens \(Cell.maxLocks) Werte je Schlag. Mit ↑↓ im Tracker die Zeile wechseln."
                     : "In dieser Zeile spielt kein Schlag – Schritt-Werte wirken erst, wenn hier eine Note steht.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 11))
        .controlSize(.small)
    }
}
