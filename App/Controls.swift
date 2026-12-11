import MusikEngine
import SwiftUI

/// Kompakter Regler: Label, Slider, Wert. Doppelklick aufs Label setzt den Standardwert.
/// Klick auf den Wert öffnet ein Eingabefeld: Zahl tippen (z. B. „120“, „1.5 k“, „80 ms“), Return übernimmt.
/// Jede Bewegung ist ein eigener Rückgängig-Schritt (wenn `undoable`).
struct ParamSlider: View {
    @Environment(Session.self) private var session
    let label: String
    let format: (Float) -> String
    @Binding var value: Float
    var defaultValue: Float? = nil
    var labelWidth: CGFloat = 88
    var undoable = true
    /// Schritt-Modus: nil = normal, .free = Grundwert (grau), .locked = eigener Wert für diesen Schritt
    var lock: LockState? = nil
    var onClearLock: (() -> Void)? = nil
    /// Wert kommt gerade live aus einem Effekt-Pattern (Anzeige in Akzentfarbe)
    var live = false
    /// Farbe für Live-Werte (orange = Effekt-Pattern, violett = LFO)
    var liveTint: Color = Theme.accent

    enum LockState { case free, locked }

    @State private var editing = false
    @State private var text = ""
    @FocusState private var fieldFocused: Bool

    init(label: String, format: @escaping (Float) -> String, value: Binding<Float>,
         defaultValue: Float? = nil, labelWidth: CGFloat = 88, undoable: Bool = true,
         lock: LockState? = nil, onClearLock: (() -> Void)? = nil, live: Bool = false, liveTint: Color = Theme.accent) {
        self.live = live
        self.liveTint = liveTint
        self.label = label
        self.format = format
        self._value = value
        self.defaultValue = defaultValue
        self.labelWidth = labelWidth
        self.undoable = undoable
        self.lock = lock
        self.onClearLock = onClearLock
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
                .onTapGesture(count: 2) {
                    guard let defaultValue, defaultValue != value else { return }
                    checkpoint()
                    value = defaultValue
                }
            Slider(value: $value, in: 0...1) { began in
                if began { checkpoint() }
            }
            .controlSize(.mini)
            .tint(live ? liveTint : (lock == .locked ? Theme.accent : nil))
            .opacity(lock == .free ? 0.55 : 1)
            if editing {
                TextField("", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 11).monospacedDigit())
                    .frame(width: 62)
                    .focused($fieldFocused)
                    .onSubmit(commit)
                    #if os(macOS)
                    .onExitCommand { editing = false }
                    #endif
                    .onChange(of: fieldFocused) { _, focused in if !focused { editing = false } }
            } else {
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(live ? AnyShapeStyle(liveTint) : lock == .locked ? AnyShapeStyle(Theme.accent)
                                     : lock == .free ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .frame(width: 62, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        text = format(value)
                        editing = true
                        DispatchQueue.main.async { fieldFocused = true }
                    }
                    .help(live ? "Live-Wert – ein Effekt-Pattern oder LFO bewegt diesen Regler gerade. Der Regler stellt den Grundwert ein."
                          : "Klicken, um einen Wert einzutippen")
            }
            if lock != nil {
                Button {
                    onClearLock?()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .opacity(lock == .locked ? 1 : 0)
                .disabled(lock != .locked)
                .help("Schritt-Wert entfernen – der Schritt nimmt wieder den Grundwert")
                .frame(width: 12)
            }
        }
        .font(.system(size: 11))
    }

    private func checkpoint() {
        if undoable { session.checkpoint() }
    }

    private func commit() {
        editing = false
        guard let u = ValueEntry.solve(text, current: value, format: format), abs(u - value) > 1e-6 else { return }
        checkpoint()
        value = u
    }
}

/// Wandelt eine getippte Eingabe in eine Reglerstellung 0…1 um – über die Anzeige des Reglers selbst,
/// damit es für jeden Parameter (Hz, ms, dB, %, Halbtöne, Listen) ohne eigene Umkehrfunktion funktioniert.
enum ValueEntry {
    static func solve(_ input: String, current: Float, format: (Float) -> String) -> Float? {
        let typed = input.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return nil }
        let samples = (0...2000).map { Float($0) / 2000 }

        // Text-Werte wie „aus“, „Mitte“, „LP“, „Freeze“: passende Anzeige suchen
        guard let target = number(typed, fallbackUnit: unit(of: format(current))) else {
            let lower = typed.lowercased()
            return samples.first { format($0).lowercased().hasPrefix(lower) }
                ?? samples.first { format($0).lowercased().contains(lower) }
        }
        var best: Float?
        var bestError = Double.infinity
        for u in samples {
            guard let v = number(format(u), fallbackUnit: nil) else { continue }
            let error = abs(v - target)
            if error < bestError - 1e-9 {
                bestError = error
                best = u
            }
        }
        return best
    }

    /// Einheit einer Anzeige („80 ms“ → „ms“)
    static func unit(of display: String) -> String? {
        let letters = display.drop { !$0.isLetter && $0 != "%" }
        let u = letters.prefix { $0.isLetter || $0 == "%" }
        return u.isEmpty ? nil : String(u)
    }

    /// Zahl in Grundeinheit (Hz, Sekunden, dB …); L/R beim Panorama als Vorzeichen
    static func number(_ raw: String, fallbackUnit: String?) -> Double? {
        var s = raw.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        var sign = 1.0
        if s.hasPrefix("L") || s.hasPrefix("l") { sign = -1; s.removeFirst() }
        else if s.hasPrefix("R") || s.hasPrefix("r") { s.removeFirst() }
        s = s.trimmingCharacters(in: .whitespaces)
        let numberPart = s.prefix { $0.isNumber || $0 == "." || $0 == "-" || $0 == "+" }
        guard let value = Double(numberPart) else {
            if raw.lowercased().hasPrefix("mitte") || raw.uppercased() == "C" { return 0 }
            return nil
        }
        let rest = s.dropFirst(numberPart.count).trimmingCharacters(in: .whitespaces)
        let unit = rest.isEmpty ? (fallbackUnit ?? "") : String(rest.prefix { $0.isLetter || $0 == "%" })
        let factor: Double
        switch unit.lowercased() {
        case "k", "khz": factor = 1000
        case "ms": factor = 0.001
        default: factor = 1
        }
        return sign * value * factor
    }
}

struct PeakMeter: View {
    @Environment(Session.self) private var session

    var body: some View {
        Group {
            let peak = CGFloat(min(session.live.masterPeak, 1))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.08))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [.green, .yellow, .red],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * peak)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: geo.size.width * peak)
                        }
                }
            }
        }
        .frame(width: 90, height: 8)
        .help("Ausgangspegel")
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(Theme.accent.opacity(0.9))
    }
}

extension Binding where Value == Float {
    /// Zeigt den Live-Wert (z. B. vom LFO bewegt), schreibt aber weiter den Grundwert
    func showing(_ live: Float?) -> Binding<Float> {
        guard let live else { return self }
        return Binding(get: { live }, set: { wrappedValue = $0 })
    }
}

/// Stufenschalter aus Tasten, die sich die Breite teilen – passt sich der Breite des Einstellungsfensters an
/// (ein Segment-Picker dagegen erzwingt seine volle Breite und schneidet den Inhalt ab).
struct StepButtons: View {
    let count: Int
    let selected: Int
    let title: (Int) -> String
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let on = i == selected
                Button {
                    if !on { choose(i) }
                } label: {
                    Text(title(i))
                        .font(.system(size: 10, weight: on ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .padding(.horizontal, 2)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 20)
                        .foregroundStyle(on ? Color.black : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 4).fill(on ? Theme.accent : Color.white.opacity(0.08)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
