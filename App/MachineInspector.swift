import MusikEngine
import SwiftUI

/// Rechte Seitenleiste in der Maschinen-Ansicht – zeigt, was ausgewählt ist.
struct MachineInspector: View {
    @Environment(Session.self) private var session

    var body: some View {
        switch session.machineSelection {
        case .node(.track):
            InspectorView()
        case .node(.effect(let slot)):
            if let machine = session.graph.effect(slot) {
                EffectInspector(machine: machine)
            } else {
                MachineHelp()
            }
        case .node(.master):
            MasterInspector()
        case .node(.lfo(let slot)):
            if let lfo = session.graph.lfo(slot) {
                LFOInspector(lfo: lfo)
            } else {
                MachineHelp()
            }
        case .connection(let from, let to):
            ConnectionInspector(from: from, to: to)
        case nil:
            MachineHelp()
        }
    }
}

private struct EffectInspector: View {
    @Environment(Session.self) private var session
    let machine: EffectMachine

    var body: some View {
        let node = NodeID.effect(machine.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("EFFEKT · \(machine.kind.name.uppercased())")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.effect)
                        .help("Ein Effekt bearbeitet den Klang, der über Kabel hineinläuft")
                    HStack {
                        TextField("Name", text: Binding(get: { machine.name },
                                                        set: { session.renameEffect(slot: machine.id, $0) }))
                            .textFieldStyle(.plain)
                            .font(.system(size: 16, weight: .semibold))
                        EffectStateButtons(slot: machine.id, large: true)
                    }
                    Text(machine.kind.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if machine.kind == .vocoder {
                    VocoderSection(machine: machine)
                }

                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(text: machine.kind.name)
                    ForEach(machine.kind.params, id: \.self) { p in
                        if machine.kind.isMomentary(p) {
                            HoldButton(slot: machine.id)
                        } else {
                            // Läuft ein Effekt-Pattern, zeigt der Regler den Live-Wert (wie in Buzz)
                            let live = session.live.effectValue(slot: machine.id, param: p)
                            let binding = Binding<Float>(
                                get: { live ?? session.effectParam(slot: machine.id, p) },
                                set: { session.setEffectParam(slot: machine.id, p, $0) }
                            )
                            ParamSlider(label: machine.kind.label(p),
                                        format: { session.effectDisplay(machine.kind, p, $0) },
                                        value: binding, defaultValue: machine.kind.defaultValue(p),
                                        live: live != nil,
                                        liveTint: session.lfoNames(moving: node, space: .effect, param: p).isEmpty
                                            ? Theme.accent : Theme.lfo)
                        }
                    }
                }

                HStack {
                    Button {
                        session.openEffectPattern(slot: machine.id)
                    } label: {
                        Label(machine.patterns.isEmpty ? "Effekt-Pattern anlegen" : "Effekt-Patterns (\(machine.patterns.count))",
                              systemImage: "tablecells")
                    }
                    .help("Regler im Takt bewegen – im Effekt-Tracker der Pattern-Ansicht")
                    if session.workspace == .pattern {
                        Text("Leuchtende Regler zeigen beim Abspielen die Live-Werte.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11))

                ConnectionList(title: "Eingänge", connections: session.graph.inputs(of: node))
                ConnectionList(title: "Ausgänge", connections: session.graph.outputs(of: node), connectFrom: node)

                Button("Effekt löschen", role: .destructive) { session.removeEffect(slot: machine.id) }
                    .font(.system(size: 11))
            }
            .padding(14)
        }
        .background(Theme.panel)
    }
}

private struct MasterInspector: View {
    @Environment(Session.self) private var session

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Master").font(.system(size: 16, weight: .semibold))
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(text: "Ausgang")
                    ParamSlider(label: "Lautstärke", format: { MasterVolume.display($0) },
                                value: Binding(get: { session.graph.masterVolume },
                                               set: { session.setMasterVolume($0) }),
                                defaultValue: MasterVolume.defaultValue)
                    PeakMeter()
                }
                TempoSection()
                MixerSection()
                ConnectionList(title: "Eingänge", connections: session.graph.inputs(of: .master))
            }
            .padding(14)
        }
        .background(Theme.panel)
    }
}

/// Tempo: Grundtempo und Tempowechsel im Song (dieselben wie in der Tempo-Spur des Arrangements)
private struct TempoSection: View {
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(text: "Tempo")
                Spacer()
                Button {
                    let last = session.song.tempo.last?.bar ?? -4
                    let bar = min(maxBars - 1, max(session.song.loopStart, last + 4))
                    session.setTempoMark(bar: bar, bpm: session.tempo(atBar: bar))
                } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Tempowechsel anlegen – im Song auch in der Tempo-Spur unter dem Lineal")
            }
            row(label: "Grundtempo", bpm: session.bpm) { session.setBPM($0) }
            ForEach(session.song.tempo, id: \.bar) { m in
                row(label: "ab Takt \(m.bar + 1)", bpm: m.bpm) { session.setTempoMark(bar: m.bar, bpm: $0) }
                    .contextMenu {
                        Button("Löschen", role: .destructive) { session.removeTempoMark(bar: m.bar) }
                    }
            }
            if !session.song.tempo.isEmpty {
                Text("Tempowechsel wirken im Song-Modus.").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
    }

    private func row(label: String, bpm: Float, set: @escaping (Float) -> Void) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Text("\(Int(bpm.rounded())) BPM").font(Theme.monoSmall)
            Stepper("", value: Binding(get: { Double(bpm) }, set: { set(Float($0)) }), in: 20...400, step: 1)
                .labelsHidden()
                .controlSize(.mini)
        }
    }
}

/// Mixer: Kanal-Lautstärke je Maschine, kompakt untereinander
private struct MixerSection: View {
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: "Kanäle")
            ForEach(session.visibleTracks, id: \.self) { t in
                let v = session.voices[t]
                HStack(spacing: 6) {
                    Text(v.name).font(.system(size: 11)).lineLimit(1)
                        .foregroundStyle(v.muted ? .secondary : .primary)
                        .frame(width: 84, alignment: .leading)
                    Slider(value: Binding(get: { v.volume }, set: { session.setChannelVolume(track: t, $0) }), in: 0...1) { began in
                        if began { session.checkpoint() }
                    }
                    .controlSize(.mini)
                    Text(ChannelVolume.display(v.volume)).font(Theme.monoSmall).foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .trailing)
                }
                .onTapGesture(count: 2) { session.checkpoint(); session.setChannelVolume(track: t, ChannelVolume.unity) }
                .help("Lautstärke von „\(v.name)“ – Doppelklick: 0 dB")
            }
        }
    }
}

private struct ConnectionInspector: View {
    @Environment(Session.self) private var session
    let from: NodeID
    let to: NodeID

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Verbindung").font(.system(size: 16, weight: .semibold))
            ConnectionList(title: "Lautstärke", connections: session.graph.connections.filter { $0.from == from && $0.to == to })
            Text("Wie in Buzz: Jede Verbindung hat ihre eigene Lautstärke. So wird aus einer Verbindung zum Delay ein Send.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel)
    }
}

private struct MachineHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Maschinen").font(.system(size: 16, weight: .semibold))
            Group {
                Text("Blau = Generatoren: sie erzeugen Klang und haben je eine Spur im Tracker (höchstens \(maxTracks)).")
                Text("Braun = Effekte: sie bearbeiten den Klang, der über Kabel hineinläuft. Grau = Ausgang.")
                Text("Violett = LFOs: sie bewegen Regler anderer Maschinen automatisch (gestricheltes Steuerkabel).")
                Text("• „Neue Maschine“ (oben oder Rechtsklick auf freie Fläche): Generator, Effekt oder LFO anlegen")
                Text("• LFO: vom violetten Punkt auf eine Maschine ziehen – oder Rechtsklick auf eine Maschine → „Mit LFO bewegen“")
                Text("• Kasten ziehen: verschieben")
                Text("• Punkt am rechten Rand ziehen oder ⇧ + Ziehen: verbinden")
                Text("• Pfeil anklicken: Lautstärke der Verbindung")
                Text("• M = stumm, S = solo (Generatoren), B = Bypass (Effekte)")
                Text("• Auswahl + ⌫: löschen (Generator oder Effekt) – ⌘Z bringt alles zurück")
                Text("• Doppelklick: Pattern öffnen")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel)
    }
}

/// Liste von Verbindungen mit Lautstärke-Reglern; optional mit „Verbinden mit …“.
struct ConnectionList: View {
    @Environment(Session.self) private var session
    let title: String
    let connections: [Connection]
    var connectFrom: NodeID? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(text: title)
                Spacer()
                if let from = connectFrom {
                    let targets = session.graph.nodes.filter { session.canConnect(from, $0) }
                    Menu {
                        ForEach(targets, id: \.self) { t in
                            Button(session.displayName(t)) { session.connect(from, t) }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(targets.isEmpty)
                    .help("Verbinden mit …")
                }
            }
            if connections.isEmpty {
                Text("keine").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            ForEach(connections, id: \.key) { c in
                HStack(spacing: 6) {
                    Text("\(session.displayName(c.from)) → \(session.displayName(c.to))")
                        .lineLimit(1)
                        .frame(width: 118, alignment: .leading)
                        .foregroundStyle(.secondary)
                    Slider(value: Binding(get: { session.graph.connections.first { $0.key == c.key }?.gain ?? 0 },
                                          set: { session.setConnectionGain(c.from, c.to, $0) }),
                           in: 0...1.5) { began in
                        if began { session.checkpoint() }
                    }
                        .controlSize(.mini)
                    Text(String(format: "%.0f %%", c.gain * 100))
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                    Button {
                        session.disconnect(c.from, c.to)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Trennen")
                }
                .font(.system(size: 11))
            }
        }
    }
}

/// Moment-Taster für Stutter: läuft, solange er gedrückt ist.
struct HoldButton: View {
    @Environment(Session.self) private var session
    let slot: Int
    @State private var pressed = false

    var body: some View {
        HStack(spacing: 10) {
            Group {
                let active = pressed || session.live.effectActive[slot]
                Text("HOLD")
                    .font(.system(size: 11, weight: .heavy))
                    .frame(width: 70, height: 34)
                    .background(active ? Theme.accent : Color.white.opacity(0.08))
                    .foregroundStyle(active ? Color.black : Color.primary)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !pressed {
                            pressed = true
                            session.setEffectParam(slot: slot, 0, 1)
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        session.setEffectParam(slot: slot, 0, 0)
                    }
            )
            Text("Gedrückt halten wiederholt das zuletzt Gespielte")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }
}
