import MusikEngine
import SwiftUI

/// Bass-Synth im Inspector: Klaviatur zum Vorhören, Regler nach Gruppen.
struct BassSection: View {
    @Environment(Session.self) private var session
    let track: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    SectionTitle(text: "Klaviatur")
                    Spacer()
                    Stepper("Oktave \(session.editOctave)", value: Binding(
                        get: { session.editOctave }, set: { session.editOctave = $0 }), in: 0...6)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .help("Oktave für die Noteneingabe (auch * und / im Tracker)")
                }
                MiniKeyboard(track: track)
                Text("Im Tracker: Tonhöhen-Spalte anwählen und Noten tippen – Y/Z S X D C V G B H N J M (untere Reihe), Q 2 W 3 E R 5 T 6 Z/Y 7 U (obere Reihe).")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(BassParam.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 5) {
                    SectionTitle(text: group.rawValue)
                    ForEach(BassParam.allCases.filter { $0.group == group }) { p in
                        BassControl(track: track, param: p)
                    }
                }
            }
        }
    }
}

/// Poly-Synth im Inspector: Akkord-Auswahl als Tasten, Klaviatur, Regler nach Gruppen.
struct PolySection: View {
    @Environment(Session.self) private var session
    let track: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    SectionTitle(text: "Klaviatur")
                    Spacer()
                    Stepper("Oktave \(session.editOctave)", value: Binding(
                        get: { session.editOctave }, set: { session.editOctave = $0 }), in: 0...6)
                        .font(.system(size: 11))
                        .monospacedDigit()
                }
                MiniKeyboard(track: track)
                Text("Eine Note im Tracker spielt den ganzen Akkord. Mit „Schritt-Werte“ bekommt jede Zeile ihren eigenen Akkord.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ChordPicker(track: track)
            ForEach(PolyParam.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 5) {
                    SectionTitle(text: group.rawValue)
                    ForEach(PolyParam.allCases.filter { $0.group == group && $0 != .chord }) { p in
                        PolyControl(track: track, param: p)
                    }
                }
            }
        }
    }
}

/// Akkord-Tasten: ein Klick wählt (im Schritt-Modus: nur für die Zeile unter dem Cursor)
struct ChordPicker: View {
    @Environment(Session.self) private var session
    let track: Int
    /// Regler-Nummer des Akkords im Generator (Poly oder Blech)
    var param: Int = PolyParam.chord.rawValue
    var get: ((Session) -> Float)? = nil
    var set: ((Session, Float) -> Void)? = nil

    var body: some View {
        let binding = session.lockable(track: track, param: param,
                                       get: { get?(session) ?? session.voices[track][PolyParam.chord] },
                                       set: { v in
                                           if let set { set(session, v) } else { session.setPolyParam(track: track, .chord, v) }
                                       })
        let current = min(PolyParam.chordNames.count - 1, Int(PolyParam.chord.mapped(binding.wrappedValue)))
        let locked = session.lockState(track: track, param: param) == .locked
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                SectionTitle(text: "Akkordtyp")
                if locked {
                    Text("Schritt-Wert").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    Button {
                        session.clearLockAction(track: track, param: param)()
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(PolyParam.chordNames.indices, id: \.self) { i in
                    Button {
                        session.checkpoint()
                        binding.wrappedValue = PolyParam.chordValue(i)
                        if !session.isPlaying { session.audition(track: track) }
                    } label: {
                        Text(PolyParam.chordNames[i])
                            .font(.system(size: 10, weight: i == current ? .bold : .regular))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 20)
                            .foregroundStyle(i == current ? Color.black : Color.primary)
                            .background(i == current ? (locked ? Theme.accent : Theme.pitch) : Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .help(PolyParam.chord.help)
    }
}

private struct PolyControl: View {
    @Environment(Session.self) private var session
    static let space: ModSpace = .poly
    let track: Int
    let param: PolyParam

    var body: some View {
        let binding = session.lockable(track: track, param: param.rawValue,
                                       get: { session.voices[track][param] },
                                       set: { session.setPolyParam(track: track, param, $0) })
        let value = binding.wrappedValue
        Group {
            if let steps = param.steps {
                HStack(spacing: 8) {
                    Text(param.label)
                        .foregroundStyle(.secondary)
                        .frame(width: 88, alignment: .leading)
                    StepButtons(count: steps, selected: min(steps - 1, Int(value * Float(steps))),
                                title: { param.display((Float($0) + 0.5) / Float(steps)) },
                                choose: { session.checkpoint(); binding.wrappedValue = (Float($0) + 0.5) / Float(steps) })
                }
                .font(.system(size: 11))
            } else {
                let live = session.live.trackMod(track: track, space: Self.space, param: param.rawValue)
                ParamSlider(label: param.label, format: { param.display($0) }, value: binding.showing(live),
                            defaultValue: param.defaultValue,
                            lock: session.lockState(track: track, param: param.rawValue),
                            onClearLock: session.clearLockAction(track: track, param: param.rawValue),
                            live: live != nil, liveTint: Theme.lfo)
            }
        }
        .help(param.help)
    }
}

private struct BassControl: View {
    @Environment(Session.self) private var session
    static let space: ModSpace = .bass
    let track: Int
    let param: BassParam

    var body: some View {
        let binding = session.lockable(track: track, param: param.rawValue,
                                       get: { session.voices[track][param] },
                                       set: { session.setBassParam(track: track, param, $0) })
        let value = binding.wrappedValue
        Group {
            if let steps = param.steps {
                HStack(spacing: 8) {
                    Text(param.label)
                        .foregroundStyle(.secondary)
                        .frame(width: 88, alignment: .leading)
                    StepButtons(count: steps, selected: min(steps - 1, Int(value * Float(steps))),
                                title: { param.display((Float($0) + 0.5) / Float(steps)) },
                                choose: { binding.wrappedValue = (Float($0) + 0.5) / Float(steps) })
                }
                .font(.system(size: 11))
            } else {
                let live = session.live.trackMod(track: track, space: Self.space, param: param.rawValue)
                ParamSlider(label: param.label, format: { param.display($0) }, value: binding.showing(live),
                            defaultValue: param.defaultValue,
                            lock: session.lockState(track: track, param: param.rawValue),
                            onClearLock: session.clearLockAction(track: track, param: param.rawValue),
                            live: live != nil, liveTint: Theme.lfo)
            }
        }
        .help(param.help)
    }
}

/// Zwei Oktaven ab der Eingabe-Oktave; Klick spielt die Note.
struct MiniKeyboard: View {
    @Environment(Session.self) private var session
    let track: Int

    private static let whiteSemis = [0, 2, 4, 5, 7, 9, 11]
    private static let blackSemis: [(semi: Int, afterWhite: Int)] = [(1, 0), (3, 1), (6, 3), (8, 4), (10, 5)]

    var body: some View {
        let octave = session.editOctave
        GeometryReader { geo in
            let whites = 14
            let w = geo.size.width / CGFloat(whites)
            ZStack(alignment: .topLeading) {
                ForEach(0..<whites, id: \.self) { i in
                    let semi = (i / 7) * 12 + Self.whiteSemis[i % 7]
                    key(note: octave * 12 + 12 + semi, black: false, label: i % 7 == 0 ? Note.name(octave * 12 + 12 + semi) : nil)
                        .frame(width: w - 1, height: geo.size.height)
                        .offset(x: CGFloat(i) * w)
                }
                ForEach(0..<10, id: \.self) { i in
                    let o = i / 5, b = Self.blackSemis[i % 5]
                    key(note: octave * 12 + 12 + o * 12 + b.semi, black: true, label: nil)
                        .frame(width: w * 0.62, height: geo.size.height * 0.6)
                        .offset(x: CGFloat(o * 7 + b.afterWhite + 1) * w - w * 0.31)
                }
            }
        }
        .frame(height: 54)
    }

    private func key(note midi: Int, black: Bool, label: String?) -> some View {
        Button {
            session.audition(track: track, velocity: 0xC0, pitch: midi - Note.base)
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(black ? Color(white: 0.12) : Color(white: 0.82))
                if let label {
                    Text(label).font(.system(size: 8, design: .monospaced)).foregroundStyle(.black.opacity(0.6))
                        .padding(.bottom, 2)
                }
            }
        }
        .buttonStyle(.plain)
        .help(Note.name(midi))
    }
}

/// Notennamen wie im Tracker: C-2, C#2 … (Tonhöhe 0 = C-2 = MIDI 36)
enum Note {
    static let base = 36
    private static let names = ["C-", "C#", "D-", "D#", "E-", "F-", "F#", "G-", "G#", "A-", "A#", "B-"]

    static func name(_ midi: Int) -> String {
        let m = max(0, midi)
        return names[m % 12] + "\(m / 12 - 1)"
    }

    static func name(pitch: Int) -> String { name(base + pitch) }

    /// Tracker-Tastatur nach physischer Taste (macOS keyCode, unabhängig von QWERTZ/QWERTY) → Halbton ab C
    static let keyCodeSemitones: [UInt16: Int] = [
        6: 0, 1: 1, 7: 2, 2: 3, 8: 4, 9: 5, 5: 6, 11: 7, 4: 8, 45: 9, 38: 10, 46: 11, 43: 12,  // untere Reihe
        12: 12, 19: 13, 13: 14, 20: 15, 14: 16, 15: 17, 23: 18, 17: 19, 22: 20, 16: 21, 26: 22, 32: 23,
        34: 24, 25: 25, 31: 26, 29: 27, 35: 28,                                                // obere Reihe
    ]

    /// Ersatz ohne keyCode (iOS): nach Zeichen, QWERTY
    static let characterSemitones: [Character: Int] = [
        "z": 0, "s": 1, "x": 2, "d": 3, "c": 4, "v": 5, "g": 6, "b": 7, "h": 8, "n": 9, "j": 10, "m": 11, ",": 12,
        "q": 12, "2": 13, "w": 14, "3": 15, "e": 16, "r": 17, "5": 18, "t": 19, "6": 20, "y": 21, "7": 22, "u": 23,
        "i": 24, "9": 25, "o": 26, "0": 27, "p": 28,
    ]
}
