import MusikEngine
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ContentView: View {
    @Environment(Session.self) private var session

    var body: some View {
        @Bindable var session = session

        VStack(spacing: 0) {
            TransportBar()
            Divider()
            HStack(spacing: 0) {
                switch session.workspace {
                case .pattern:
                    VStack(spacing: 0) {
                        PatternAreaBar()
                        Divider()
                        if session.patternArea == .tracks { TrackerView() } else { EffectTrackerView() }
                    }
                    SidePanel {
                        if session.patternArea == .tracks { InspectorView() } else { MachineInspector() }
                    }
                case .machines:
                    MachineView()
                    SidePanel { MachineInspector() }
                case .song:
                    SongView()
                    SidePanel { SongInspector() }
                }
            }
        }
        .background(Theme.background)
        .navigationTitle(session.documentURL?.deletingPathExtension().lastPathComponent ?? "NIOnode")
        .frame(minWidth: TrackerMetrics.totalWidth(columns: 8) + 380, minHeight: 640)
        .alert("Audio", isPresented: Binding(get: { session.audioError != nil },
                                              set: { if !$0 { session.audioError = nil } })) {
            Button("OK") { session.audioError = nil }
        } message: {
            Text(session.audioError ?? "")
        }
    }
}

/// Einstellungsfenster rechts: am linken Rand mit der Maus breiter oder schmaler ziehen (Breite wird gemerkt).
private struct SidePanel<Content: View>: View {
    @AppStorage("inspectorWidth") private var width: Double = 440
    @State private var dragStart: Double?
    @ViewBuilder var content: Content

    static var range: ClosedRange<Double> { 320...760 }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1)
                .overlay {
                    Color.clear
                        .frame(width: 9)
                        .contentShape(Rectangle())
                        #if os(macOS)
                        .onHover { inside in
                            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                        }
                        #endif
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { v in
                                    if dragStart == nil { dragStart = width }
                                    width = (dragStart! - v.translation.width).clamped(to: Self.range)
                                }
                                .onEnded { _ in dragStart = nil }
                        )
                        .help("Ziehen, um das Einstellungsfenster breiter oder schmaler zu machen")
                }
            content
                .frame(minWidth: 0, maxWidth: .infinity)
                .frame(width: width.clamped(to: Self.range))
                .clipped()
        }
    }
}
