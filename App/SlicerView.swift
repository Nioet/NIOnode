import MusikEngine
import SwiftUI
import UniformTypeIdentifiers

/// Slicer-Bereich im Inspector: Wellenform mit Scheiben, Laden per Knopf oder Drag & Drop, Regler.
struct SlicerSection: View {
    @Environment(Session.self) private var session
    let track: Int
    @State private var importing = false
    @State private var loading = false
    @State private var error: String?
    @State private var dropTargeted = false

    var body: some View {
        let voice = session.voices[track]

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(text: "Sample")
                Spacer()
                if loading { ProgressView().controlSize(.mini) }
                Button("Laden …") { importing = true }
                    .controlSize(.small)
                if voice.sample != nil {
                    Button {
                        session.setSample(track: track, nil)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Sample entfernen")
                }
            }

            Waveform(track: track, sample: voice.sample,
                     slices: Int(SlicerParam.slices.mapped(voice[.slices])), targeted: dropTargeted) {
                importing = true
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                load(url)
                return true
            } isTargeted: { dropTargeted = $0 }

            if let sample = voice.sample {
                Text("\(sample.name) · \(String(format: "%.2f s", sample.duration)) · \(sample.channels == 2 ? "Stereo" : "Mono")")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let error {
                Text(error).font(.system(size: 10)).foregroundStyle(.red)
            }

            SectionTitle(text: "Slicer").padding(.top, 6)
            ForEach(SlicerParam.allCases) { p in
                SlicerControl(track: track, param: p)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { load(url) }
        }
    }

    private func load(_ url: URL) {
        loading = true
        error = nil
        Task {
            defer { loading = false }
            do {
                try await session.loadSample(track: track, from: url)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Ein Slicer-Parameter: Stufenschalter (Modus, Sync) oder Regler.
private struct SlicerControl: View {
    @Environment(Session.self) private var session
    static let space: ModSpace = .slicer
    let track: Int
    let param: SlicerParam

    var body: some View {
        let binding = session.lockable(track: track, param: param.rawValue,
                                       get: { session.voices[track][param] },
                                       set: { session.setSlicerParam(track: track, param, $0) })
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

/// Wellenform mit Scheiben-Raster; Klick auf eine Scheibe spielt sie.
private struct Waveform: View {
    @Environment(Session.self) private var session
    let track: Int
    let sample: Sample?
    let slices: Int
    let targeted: Bool
    let onLoad: () -> Void

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35))
            if let sample {
                let overview = OverviewCache.overview(for: sample)
                Group {
                    canvas(overview: overview, playing: session.live.slices[track])
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    guard sample.frames > 0 else { return }
                    let slice = Int(tap.location.x / max(1, width) * CGFloat(slices))
                    session.auditionSlice(track: track, slice: min(slices - 1, max(0, slice)))
                })
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "waveform.badge.plus").font(.system(size: 20))
                    Text("Audiodatei hierher ziehen").font(.system(size: 11))
                    Button("oder laden …", action: onLoad).buttonStyle(.borderless).font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
            }
            if targeted {
                RoundedRectangle(cornerRadius: 5).stroke(Theme.accent, lineWidth: 2)
            }
        }
        .frame(height: 96)
        .background(GeometryReader { geo in Color.clear.preference(key: WidthKey.self, value: geo.size.width) })
        .onPreferenceChange(WidthKey.self) { width = $0 }
    }

    @State private var width: CGFloat = 300

    private func canvas(overview: [Float], playing: Int) -> some View {
        Canvas { ctx, size in
            let n = max(1, slices)
            let sliceW = size.width / CGFloat(n)
            if playing >= 0 && playing < n {
                ctx.fill(Path(CGRect(x: CGFloat(playing) * sliceW, y: 0, width: sliceW, height: size.height)),
                         with: .color(Theme.accent.opacity(0.28)))
            }
            // Wellenform
            let mid = size.height / 2
            let count = overview.count
            if count > 0 {
                var path = Path()
                let barW = size.width / CGFloat(count)
                for (i, v) in overview.enumerated() {
                    let h = max(0.5, CGFloat(v) * (mid - 4))
                    path.addRect(CGRect(x: CGFloat(i) * barW, y: mid - h, width: max(1, barW - 0.3), height: h * 2))
                }
                ctx.fill(path, with: .color(Theme.accent.opacity(0.75)))
            }
            // Scheiben-Grenzen und Nummern
            for i in 0..<n {
                let x = CGFloat(i) * sliceW
                if i > 0 {
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.18)))
                }
                if sliceW >= 13 {
                    ctx.draw(Text("\(i)").font(.system(size: 8, design: .monospaced)).foregroundColor(.white.opacity(0.5)),
                             at: CGPoint(x: x + 2, y: 2), anchor: .topLeading)
                }
            }
        }
    }
}

/// Wellenform-Übersicht je Sample nur einmal berechnen.
@MainActor
private enum OverviewCache {
    static var cache: [UUID: [Float]] = [:]

    static func overview(for sample: Sample) -> [Float] {
        if let hit = cache[sample.id] { return hit }
        if cache.count > 16 { cache.removeAll() }
        let o = sample.overview(buckets: 320)
        cache[sample.id] = o
        return o
    }
}

private struct WidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 300
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
