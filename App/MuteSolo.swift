import MusikEngine
import SwiftUI

/// Stumm- und Solo-Schalter einer Spur – für Maschinen-Kästen und Inspector.
struct MuteSoloButtons: View {
    @Environment(Session.self) private var session
    let track: Int
    var large = false

    var body: some View {
        let voice = session.voices[track]
        HStack(spacing: large ? 4 : 3) {
            MuteSoloButton(label: large ? "Stumm" : "M", on: voice.muted, color: .orange,
                           help: "Stumm schalten", large: large) {
                session.setMuted(track: track, !voice.muted)
            }
            MuteSoloButton(label: large ? "Solo" : "S", on: voice.solo, color: .yellow,
                           help: "Solo – nur Solo-Spuren sind zu hören", large: large) {
                session.setSolo(track: track, !voice.solo)
            }
        }
    }
}

/// Oben in der Leiste: alle Spuren stumm / solo – leuchtet, sobald irgendeine Spur stumm bzw. solo ist;
/// dann hebt ein Klick das bei allen auf.
struct GlobalMuteSolo: View {
    @Environment(Session.self) private var session

    var body: some View {
        let muted = session.anyMuted, solo = session.anySolo
        HStack(spacing: 4) {
            MuteSoloButton(label: "Alle M", on: muted, color: .orange,
                           help: muted ? "Alle Spuren wieder hörbar" : "Alle Spuren stumm", large: true) {
                session.setAllMuted(!muted)
            }
            MuteSoloButton(label: "Alle S", on: solo, color: .yellow,
                           help: solo ? "Alle Solos aufheben" : "Alle Spuren solo", large: true) {
                session.setAllSolo(!solo)
            }
        }
    }
}

private struct MuteSoloButton: View {
    let label: String
    let on: Bool
    let color: Color
    let help: String
    let large: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: large ? 11 : 9, weight: .bold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, large ? 8 : 0)
                .frame(minWidth: large ? 0 : 16, minHeight: large ? 20 : 14)
                .foregroundStyle(on ? Color.black : Color.secondary)
                .background(on ? color : Color.white.opacity(large ? 0.1 : 0.12))
                .clipShape(RoundedRectangle(cornerRadius: large ? 4 : 3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
