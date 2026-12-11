import MusikEngine
import SwiftUI

/// Rechte Seitenleiste für einen LFO: Form, Tempo, Ziele mit Tiefe.
struct LFOInspector: View {
    @Environment(Session.self) private var session
    let lfo: LFO

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                LFOScope(shape: lfo.shape, phase: lfo.phase, value: session.live.lfoValue(lfo.id), muted: lfo.muted)
                    .frame(height: 74)
                shapePicker
                tempo
                targets
                help
            }
            .padding(14)
        }
        .background(Theme.panel)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MODULATOR · LFO")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Theme.lfo)
                .help("Ein LFO macht keinen Klang – er bewegt Regler anderer Maschinen")
            HStack {
                TextField("Name", text: Binding(get: { lfo.name }, set: { session.renameLFO(slot: lfo.id, $0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .semibold))
                LFOMuteButton(slot: lfo.id, large: true)
            }
            Text("Schwingt langsam und bewegt die Regler unten automatisch – ohne Eintippen.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var shapePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Form")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                ForEach(LFOShape.allCases) { shape in
                    let on = lfo.shape == shape
                    Button {
                        session.setLFOShape(slot: lfo.id, shape)
                    } label: {
                        VStack(spacing: 3) {
                            ShapeIcon(shape: shape)
                                .stroke(on ? Color.black : Theme.lfo, lineWidth: 1.5)
                                .frame(width: 30, height: 12)
                            Text(shape.name)
                                .font(.system(size: 10, weight: on ? .semibold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(on ? Color.black : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on ? Theme.lfo : Color.white.opacity(0.07)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(shape.help)
                }
            }
        }
    }

    private var tempo: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Tempo")
            HStack(spacing: 8) {
                Text("Takt").foregroundStyle(.secondary).frame(width: 88, alignment: .leading)
                Picker("", selection: Binding(get: { lfo.sync }, set: { session.setLFOSync(slot: lfo.id, $0) })) {
                    Text("Im Takt").tag(true)
                    Text("Frei (Hz)").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Im Takt: läuft mit dem Song (1/16 … 16 Takte, auch krumme wie 5/16). Frei: eigene Geschwindigkeit in Hertz.")
            }
            .font(.system(size: 11))
            ParamSlider(label: lfo.sync ? "Länge" : "Geschwindigkeit",
                        format: { LFO.rateText(sync: lfo.sync, rate: $0) },
                        value: Binding(get: { lfo.rate }, set: { session.setLFORate(slot: lfo.id, $0) }),
                        defaultValue: lfo.sync ? LFO.syncRate(rows: 16) : 0.4)
            ParamSlider(label: "Startphase",
                        format: { String(format: "%.0f°", $0 * 360) },
                        value: Binding(get: { lfo.phase }, set: { session.setLFOPhase(slot: lfo.id, $0) }),
                        defaultValue: 0)
        }
    }

    private var targets: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(text: "Ziele")
                Spacer()
                Menu {
                    TargetMenu(slot: lfo.id)
                } label: {
                    Label("Ziel hinzufügen", systemImage: "plus")
                }
                .fixedSize()
                .disabled(lfo.targets.count >= maxLFOTargets)
                .help("Welchen Regler soll der LFO bewegen? Oder in der Maschinen-Ansicht vom violetten Punkt auf eine Maschine ziehen.")
            }
            if lfo.targets.isEmpty {
                Text("Noch kein Ziel. Zieh vom violetten Punkt rechts am LFO-Kasten auf eine Maschine – oder „Ziel hinzufügen“.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(lfo.targets.enumerated()), id: \.offset) { i, target in
                TargetRow(slot: lfo.id, index: i, target: target)
            }
        }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(text: "Tipps")
            Text("""
            • Tiefe 100 % = der Regler läuft über seinen ganzen Bereich, um den eingestellten Grundwert herum. \
            Negativ = gegenläufig.
            • Mehrere LFOs mit krummen Längen (3/16, 5/16, 7/16) gegeneinander → Muster, die sich nie wiederholen.
            • Zufall auf Filter-Cutoff oder Tonhöhe im 1/16-Takt klingt glitchig; Zufall weich mit 4 Takten lebendig.
            • Der LFO setzt auf Effekt-Patterns und Schritt-Werten auf, statt sie zu ersetzen.
            """)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Untermenüs: Maschine → Regler
struct TargetMenu: View {
    @Environment(Session.self) private var session
    let slot: Int

    var body: some View {
        let nodes = session.machineNodes.filter {
            switch $0 {
            case .track, .effect: true
            default: false
            }
        }
        ForEach(nodes, id: \.self) { node in
            Menu(session.displayName(node)) {
                ForEach(session.modParams(for: node)) { p in
                    Button(p.label) {
                        session.addLFOTarget(slot: slot, LFOTarget(node: node, space: p.space, param: p.param))
                    }
                }
            }
        }
    }
}

private struct TargetRow: View {
    @Environment(Session.self) private var session
    let slot: Int
    let index: Int
    let target: LFOTarget

    var body: some View {
        let active = session.isLFOTargetActive(target)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(Theme.lfo).frame(width: 6, height: 6)
                Text(session.displayName(target.node))
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Menu {
                    ForEach(session.modParams(for: target.node)) { p in
                        Button(p.label) { session.setLFOTargetParam(slot: slot, index: index, p) }
                    }
                } label: {
                    Text(session.modParamLabel(target))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Anderen Regler dieser Maschine wählen")
                Spacer()
                Button {
                    session.removeLFOTarget(slot: slot, index: index)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Ziel entfernen")
            }
            ParamSlider(label: "Tiefe",
                        format: { u in
                            let d = Int(((u * 2 - 1) * 100).rounded())
                            return d > 0 ? "+\(d) %" : "\(d) %"
                        },
                        value: Binding(get: { (target.depth + 1) / 2 },
                                       set: { session.setLFOTargetDepth(slot: slot, index: index, $0 * 2 - 1) }),
                        defaultValue: 0.75)
            if !active {
                Text("Wirkt gerade nicht – die Spur hat inzwischen einen anderen Generator.")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.04)))
        .opacity(active ? 1 : 0.6)
    }
}

/// M = LFO stumm (Ziele stehen auf ihren Grundwerten)
struct LFOMuteButton: View {
    @Environment(Session.self) private var session
    let slot: Int
    var large = false

    var body: some View {
        let muted = session.graph.lfo(slot)?.muted ?? false
        Button {
            session.setLFOMuted(slot: slot, !muted)
        } label: {
            Text(large ? "Stumm" : "M")
                .font(.system(size: large ? 11 : 9, weight: .bold))
                .fixedSize()
                .padding(.horizontal, large ? 8 : 0)
                .frame(minWidth: large ? 0 : 16, minHeight: large ? 20 : 14)
                .foregroundStyle(muted ? Color.black : Color.secondary)
                .background(muted ? Color.orange : Color.white.opacity(large ? 0.1 : 0.12))
                .clipShape(RoundedRectangle(cornerRadius: large ? 4 : 3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Stumm – der LFO hält an, alle Ziele stehen auf ihren Grundwerten")
    }
}

/// Kleine Kurve für die Form-Tasten
struct ShapeIcon: Shape {
    let shape: LFOShape

    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = 48
        for i in 0...n {
            let x = Double(i) / Double(n)
            let y = shape.sample(x)
            let pt = CGPoint(x: r.minX + CGFloat(x) * r.width, y: r.midY - CGFloat(y) * r.height / 2)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

/// Große Anzeige: zwei Zyklen der Form, rechts der aktuelle Ausgang als Balken
private struct LFOScope: View {
    let shape: LFOShape
    let phase: Float
    let value: Float
    let muted: Bool

    var body: some View {
        HStack(spacing: 8) {
            Canvas { ctx, size in
                let mid = size.height / 2
                var axis = Path()
                axis.move(to: CGPoint(x: 0, y: mid))
                axis.addLine(to: CGPoint(x: size.width, y: mid))
                ctx.stroke(axis, with: .color(Color.white.opacity(0.12)), lineWidth: 1)
                var p = Path()
                let n = 200
                for i in 0...n {
                    let x = Double(i) / Double(n)
                    let y = shape.sample(x * 2 + Double(phase))
                    let pt = CGPoint(x: CGFloat(x) * size.width, y: mid - CGFloat(y) * (mid - 4))
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                ctx.stroke(p, with: .color(Theme.lfo.opacity(muted ? 0.35 : 1)), lineWidth: 1.8)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.3)))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            GeometryReader { geo in
                let mid = geo.size.height / 2
                let h = CGFloat(abs(value)) * (mid - 2)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.3))
                    Rectangle()
                        .fill(Theme.lfo)
                        .frame(height: max(1, h))
                        .offset(y: value >= 0 ? mid - h : mid)
                }
            }
            .frame(width: 12)
            .help("Aktueller Ausgang des LFO")
        }
    }
}
