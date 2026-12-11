import MusikEngine
import SwiftUI

/// Vocoder-Einstellungen über den Reglern: Träger wählen, Stimme anschließen, Träger-Spur nur über den Vocoder hören
struct VocoderSection: View {
    @Environment(Session.self) private var session
    let machine: EffectMachine

    var body: some View {
        let slot = machine.id
        let node = NodeID.effect(slot)
        let carrier = session.vocoderCarrier(slot: slot)
        let inputs = session.graph.inputs(of: node)
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Stimme & Träger")

            // Stimme = was über Kabel hineinläuft
            HStack(spacing: 6) {
                Image(systemName: "quote.bubble").foregroundStyle(Theme.speech).frame(width: 16)
                Text("Stimme").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                if inputs.isEmpty {
                    Menu("Stimme anschließen") {
                        ForEach(session.vocoderVoiceCandidates, id: \.self) { t in
                            Button("\(t + 1) · \(session.voices[t].name)") { session.connect(.track(t), node) }
                                .disabled(!session.canConnect(.track(t), node))
                        }
                    }
                    .font(.system(size: 11))
                    .fixedSize()
                    .help("Kabel von einer Spur (am besten Sprache) in den Vocoder legen")
                } else {
                    Text(inputs.map { session.displayName($0.from) }.joined(separator: ", "))
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
            }

            // Träger = was klingt (Tonhöhe, Klangfarbe)
            HStack(spacing: 6) {
                Image(systemName: "waveform").foregroundStyle(Theme.accent).frame(width: 16)
                Text("Träger").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                Menu(carrierName(carrier)) {
                    Section("Eingebaut") {
                        ForEach([VocoderCarrier.saw, .pulse, .noise], id: \.index) { c in
                            Button(c.name) { session.setVocoderCarrier(slot: slot, c) }
                        }
                    }
                    Section("Spur – z. B. Poly-Synth für Akkorde") {
                        ForEach(session.visibleTracks, id: \.self) { t in
                            Button("\(t + 1) · \(session.voices[t].name)") { session.setVocoderCarrier(slot: slot, .track(t)) }
                        }
                    }
                }
                .font(.system(size: 11))
                .fixedSize()
                .help("Der Träger bestimmt Tonhöhe und Klang, die Stimme nur, wie er spricht")
            }

            if case .track(let t) = carrier {
                if inputs.contains(where: { $0.from == .track(t) }) {
                    note("Träger und Stimme sind dieselbe Spur – nimm eine andere Spur als Träger.", warn: true)
                } else if !session.voices[t].enabled {
                    note("Spur \(t + 1) ist leer – lege dort einen Generator an (z. B. Poly-Synth) und spiele Noten.", warn: true)
                } else if session.vocoderCarrierHeardDirectly(slot: slot) {
                    VStack(alignment: .leading, spacing: 4) {
                        note("„\(session.voices[t].name)“ ist auch direkt zu hören (eigene Kabel).", warn: false)
                        Button("Nur über den Vocoder hören") { session.listenToCarrierOnlyThroughVocoder(slot: slot) }
                            .font(.system(size: 11))
                            .help("Entfernt die Kabel der Träger-Spur – der Vocoder liest sie trotzdem")
                    }
                } else {
                    note("Die Tonhöhe kommt aus den Noten von „\(session.voices[t].name)“.", warn: false)
                }
            } else {
                note("Tonhöhe des eingebauten Trägers mit dem Regler „Tonhöhe“ – oder im Effekt-Pattern als Melodie.",
                     warn: false)
            }
        }
    }

    private func carrierName(_ c: VocoderCarrier) -> String {
        if case .track(let t) = c { return "\(t + 1) · \(session.voices[t].name)" }
        return c.name
    }

    private func note(_ text: String, warn: Bool) -> some View {
        HStack(alignment: .top, spacing: 4) {
            if warn { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 10))
    }
}
