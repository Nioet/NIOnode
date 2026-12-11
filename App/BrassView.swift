import MusikEngine
import SwiftUI

/// Blech im Inspector: Instrument als Tasten, Klaviatur, Akkord, Regler nach Gruppen – Braaam eigene Gruppe.
struct BrassSection: View {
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
                Text("Je lauter (Velocity), desto heller und schmetternder. Lange Noten: Notenlänge „halten“, dann klingt der Ton bis zur nächsten Note.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InstrumentPicker(track: track)
            ForEach(BrassParam.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        SectionTitle(text: group.rawValue)
                        if group == .braaam {
                            Spacer()
                            Button("Braaam laden") {
                                if let p = BrassPreset.all.first(where: { $0.name == "Braaam" }) {
                                    session.applyBrassPreset(p, track: track)
                                    if !session.isPlaying { session.audition(track: track) }
                                }
                            }
                            .font(.system(size: 10))
                            .controlSize(.small)
                            .help("Lädt den Braaam: tiefer Blechsatz, Oktaven darunter, verzerrt – dann mit den Reglern hier formen")
                        }
                    }
                    if group == .braaam {
                        Text("Kino-Wucht: Tiefe legt Oktaven darunter, Dreck verzerrt, Öffnen reißt den Klang auf. Dazu einen großen Hall als Send.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if group == .section {
                        ChordPicker(track: track, param: BrassParam.chord.rawValue,
                                    get: { $0.voices[track][BrassParam.chord] },
                                    set: { $0.setBrassParam(track: track, .chord, $1) })
                    }
                    ForEach(BrassParam.allCases.filter { $0.group == group && $0 != .chord && $0 != .instrument }) { p in
                        BrassControl(track: track, param: p)
                    }
                }
            }
        }
    }
}

/// Instrument als vier große Tasten
private struct InstrumentPicker: View {
    @Environment(Session.self) private var session
    let track: Int

    var body: some View {
        let binding = session.lockable(track: track, param: BrassParam.instrument.rawValue,
                                       get: { session.voices[track][BrassParam.instrument] },
                                       set: { session.setBrassParam(track: track, .instrument, $0) })
        let count = BrassParam.instrumentNames.count
        let current = min(count - 1, Int(binding.wrappedValue * Float(count)))
        VStack(alignment: .leading, spacing: 5) {
            SectionTitle(text: "Instrument")
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { i in
                    let on = i == current
                    Button {
                        session.checkpoint()
                        binding.wrappedValue = (Float(i) + 0.5) / Float(count)
                        if !session.isPlaying { session.audition(track: track) }
                    } label: {
                        Text(BrassParam.instrumentNames[i])
                            .font(.system(size: 10.5, weight: on ? .bold : .regular))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .foregroundStyle(on ? Color.black : Color.primary)
                            .background(on ? Theme.brass : Color.white.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .help(BrassParam.instrument.help)
    }
}

private struct BrassControl: View {
    @Environment(Session.self) private var session
    static let space: ModSpace = .brass
    let track: Int
    let param: BrassParam

    var body: some View {
        let binding = session.lockable(track: track, param: param.rawValue,
                                       get: { session.voices[track][param] },
                                       set: { session.setBrassParam(track: track, param, $0) })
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
