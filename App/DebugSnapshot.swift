#if DEBUG && os(macOS)
import AppKit
import MusikEngine
import SwiftUI

/// Nur im Debug-Build: `NIOnode -snapshot /pfad/bild.png` rendert die Oberfläche in eine Datei und beendet die App.
enum DebugSnapshot {
    @MainActor
    static func runIfRequested(session: Session) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-snapshot"), i + 1 < args.count else { return }
        let url = URL(fileURLWithPath: args[i + 1])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let view = ContentView()
                .environment(session)
                .frame(width: 1440, height: 900)
                .environment(\.colorScheme, .dark)
            write(view, to: url)
            session.setCursor(track: 2, row: 3, field: TrackerField.ratchet.rawValue)
            let grid = TrackerView.debugGrid(session: session).environment(\.colorScheme, .dark)
            write(grid, to: url.deletingPathExtension().appendingPathExtension("grid.png"))
            session.select(.node(.effect(0)))
            let machines = MachineCanvas(minSize: CGSize(width: 1100, height: 600))
                .environment(session)
                .environment(\.colorScheme, .dark)
            write(machines, to: url.deletingPathExtension().appendingPathExtension("machines.png"))
            // Slicer-Inspector mit eigener Session (ohne Audio, ohne Autosave)
            var project = session.project
            project.voices[0] = Voice(name: "Break", generator: .slicer, sample: demoSample())
            let slicerSession = Session(audio: nil, autosaveURL: nil, project: project)
            let inspector = InspectorView()
                .environment(slicerSession)
                .frame(width: 350, height: 900)
                .environment(\.colorScheme, .dark)
            write(inspector, to: url.deletingPathExtension().appendingPathExtension("slicer.png"))

            // Song-Editor mit Beispiel-Sequenz
            var songProject = session.project
            songProject.banks[0].append(songProject.banks[0][0])
            songProject.banks[1].append(TrackPattern(length: 16))
            songProject.song.place(track: 0, SongRegion(bar: 0, length: 4, pattern: 0))
            songProject.song.place(track: 0, SongRegion(bar: 4, length: 4, pattern: 1))
            songProject.song.place(track: 0, SongRegion(bar: 8, length: 8, pattern: 0))
            songProject.song.place(track: 1, SongRegion(bar: 2, length: 6, pattern: 1))
            songProject.song.removeAll(track: 2)
            songProject.song.place(track: 2, SongRegion(bar: 4, length: 12, pattern: 0))
            songProject.song.place(track: 5, SongRegion(bar: 0, length: 6, pattern: 0))
            // Bass-Spur mit Acid-Linie
            songProject.voices[7] = Voice(name: "Acid", generator: .bass, bass: BassPreset.all[0].values)
            var line = TrackPattern(length: 16)
            for (row, pitch, vel) in [(0, 0, 0xE0), (2, 12, 0x90), (3, 0, 0xC0), (6, 3, 0xF0), (8, 7, 0x90),
                                      (10, 0, 0xC0), (11, 10, 0xE0), (14, 15, 0x90)] {
                line.cells[row] = Cell(velocity: vel, pitch: pitch)
            }
            songProject.banks[7] = [line]
            songProject.song.place(track: 7, SongRegion(bar: 2, length: 8, pattern: 0))
            songProject.song.setLoop(start: 0, end: 12)
            songProject.playMode = .song
            let songSession = Session(audio: nil, autosaveURL: nil, project: songProject)
            songSession.workspace = .song
            if let r = songSession.song.region(track: 0, at: 4) {
                songSession.selectRegion(SongSelection(track: 0, id: r.id))
            }
            let songView = ContentView()
                .environment(songSession)
                .frame(width: 1440, height: 900)
                .environment(\.colorScheme, .dark)
            write(songView, to: url.deletingPathExtension().appendingPathExtension("song.png"))

            // Bass-Synth: Inspector und Tracker mit Notennamen
            songSession.setCursor(track: 7, field: 1)
            let bassInspector = InspectorView()
                .environment(songSession)
                .frame(width: 350, height: 1100)
                .environment(\.colorScheme, .dark)
            write(bassInspector, to: url.deletingPathExtension().appendingPathExtension("bass.png"))
            let bassGrid = TrackerView.debugGrid(session: songSession).environment(\.colorScheme, .dark)
            write(bassGrid, to: url.deletingPathExtension().appendingPathExtension("bassgrid.png"))

            // Hall-Maschine als Send: Inspector und Maschinenansicht
            let hallSession = Session(audio: nil, autosaveURL: nil, project: session.project)
            hallSession.workspace = .machines
            _ = hallSession.addEffect(.reverb, at: Point(600, 420))
            let hallInspector = MachineInspector()
                .environment(hallSession)
                .frame(width: 350, height: 900)
                .environment(\.colorScheme, .dark)
            write(hallInspector, to: url.deletingPathExtension().appendingPathExtension("reverb.png"))

            // Snare-Paket: Schritt-Werte im Inspector und als Markierung im Tracker
            let stepSession = Session(audio: nil, autosaveURL: nil, project: Project.demo())
            stepSession.setCursor(track: 1, row: 4, field: 0)
            stepSession.editCell(track: 1, row: 4) { $0.velocity = 0xC0 }
            stepSession.setLock(track: 1, row: 4, param: TrackParam.tune.rawValue, 0.8)
            stepSession.setLock(track: 1, row: 4, param: TrackParam.fmAmount.rawValue, 0.9)
            stepSession.setLock(track: 1, row: 12, param: TrackParam.noise.rawValue, 0.7)
            stepSession.setVariation(track: 1, 0.4)
            stepSession.stepEditing = true
            let stepInspector = InspectorView()
                .environment(stepSession)
                .frame(width: 350, height: 1000)
                .environment(\.colorScheme, .dark)
            write(stepInspector, to: url.deletingPathExtension().appendingPathExtension("steps.png"))
            let stepGrid = TrackerView.debugGrid(session: stepSession).environment(\.colorScheme, .dark)
            write(stepGrid, to: url.deletingPathExtension().appendingPathExtension("stepgrid.png"))

            // Poly-Synth auf einer frei gemachten Spur, Effekt gestummt/umgangen
            let polySession = Session(audio: nil, autosaveURL: nil, project: Project.demo())
            polySession.removeGenerator(track: 6)
            polySession.addGenerator(.poly, at: Point(300, 520))
            polySession.applyPolyPreset(PolyPreset.all[1], track: 6)
            polySession.setEffectBypassed(slot: 1, true)
            polySession.setEffectMuted(slot: 3, true)
            polySession.removeGenerator(track: 5)
            let polyInspector = InspectorView().environment(polySession).frame(width: 350, height: 1250)
                .environment(\.colorScheme, .dark)
            write(polyInspector, to: url.deletingPathExtension().appendingPathExtension("poly.png"))
            polySession.workspace = .machines
            let polyMachines = ContentView().environment(polySession).frame(width: 1440, height: 900)
                .environment(\.colorScheme, .dark)
            write(polyMachines, to: url.deletingPathExtension().appendingPathExtension("polymachines.png"))
            polySession.workspace = .pattern
            let polyTracker = ContentView().environment(polySession).frame(width: 1440, height: 600)
                .environment(\.colorScheme, .dark)
            write(polyTracker, to: url.deletingPathExtension().appendingPathExtension("polytracker.png"))

            // LFO: bewegt Filter-Cutoff und Poly-Cutoff, Inspector und Steuerkabel
            if case .lfo(let slot)? = polySession.addLFO(at: Point(560, 700)) {
                polySession.setLFOShape(slot: slot, .smooth)
                polySession.setLFORate(slot: slot, LFO.syncRate(rows: 5))
                polySession.modulate(slot: slot, node: .effect(2))
                polySession.modulate(slot: slot, node: .track(6))
                polySession.setLFOTargetDepth(slot: slot, index: 1, -0.6)
                polySession.select(.node(.lfo(slot)))
                polySession.workspace = .machines
                let lfoMachines = ContentView().environment(polySession).frame(width: 1440, height: 900)
                    .environment(\.colorScheme, .dark)
                write(lfoMachines, to: url.deletingPathExtension().appendingPathExtension("lfo.png"))
                polySession.tidyMachines()
                let tidy = ContentView().environment(polySession).frame(width: 1440, height: 900)
                    .environment(\.colorScheme, .dark)
                write(tidy, to: url.deletingPathExtension().appendingPathExtension("tidy.png"))
            }

            // Effekt-Patterns: gezeichnete Automation und Effekt-Spur im Song
            let fxSession = Session(audio: nil, autosaveURL: nil, project: songProject)
            if case .effect(let slot)? = fxSession.addEffect(.delay, at: Point(600, 420)) {
                for r in 0..<16 {
                    fxSession.setEffectStep(slot: slot, param: 0, row: r, Float(r) / 15, undoable: false)
                    if r % 4 == 2 { fxSession.setEffectStep(slot: slot, param: 1, row: r, 0.9, undoable: false) }
                }
                fxSession.newEffectPattern(slot: slot)
                for r in stride(from: 0, to: 16, by: 2) {
                    fxSession.setEffectStep(slot: slot, param: 2, row: r, r % 4 == 0 ? 0.2 : 0.8, undoable: false)
                }
                _ = fxSession.addRegion(track: effectLane(slot), bar: 0, length: 4, pattern: 0)
                _ = fxSession.addRegion(track: effectLane(slot), bar: 4, length: 4, pattern: 1)
                fxSession.selectEffectPattern(slot: slot, 0)
                fxSession.openEffectPattern(slot: slot, 0)
                fxSession.setEffectCursor(slot: slot, param: 1, row: 6)
                let fxTracker = ContentView().environment(fxSession).frame(width: 1440, height: 900)
                    .environment(\.colorScheme, .dark)
                write(fxTracker, to: url.deletingPathExtension().appendingPathExtension("fxpattern.png"))
                fxSession.workspace = .song
                let fxSong = ContentView().environment(fxSession).frame(width: 1440, height: 900)
                    .environment(\.colorScheme, .dark)
                write(fxSong, to: url.deletingPathExtension().appendingPathExtension("fxsong.png"))
            }
            // Gruppen und umgestellte Spuren: Tracker und Song
            let groupSession = Session(audio: nil, autosaveURL: nil, project: songProject)
            groupSession.moveTrack(7, before: 0, group: nil)
            if groupSession.createGroup(tracks: [0, 1, 2], name: "Drums") != nil,
               let fx = groupSession.createGroup(tracks: [4, 5], name: "Klicks") {
                groupSession.setGroupColor(fx, 4)
                groupSession.setGroupCollapsed(fx, true)
            }
            groupSession.workspace = .pattern
            let groupTracker = ContentView().environment(groupSession).frame(width: 1440, height: 520)
                .environment(\.colorScheme, .dark)
            write(groupTracker, to: url.deletingPathExtension().appendingPathExtension("groups.png"))
            groupSession.workspace = .song
            let groupSong = ContentView().environment(groupSession).frame(width: 1440, height: 900)
                .environment(\.colorScheme, .dark)
            write(groupSong, to: url.deletingPathExtension().appendingPathExtension("groupsong.png"))
            groupSession.tidyMachines()
            groupSession.workspace = .machines
            let groupMachines = ContentView().environment(groupSession).frame(width: 1440, height: 900)
                .environment(\.colorScheme, .dark)
            write(groupMachines, to: url.deletingPathExtension().appendingPathExtension("groupmachines.png"))

            // Blech: Braaam auf einer frei gemachten Spur
            let brassSession = Session(audio: nil, autosaveURL: nil, project: Project.demo())
            brassSession.removeGenerator(track: 7)
            if let t = brassSession.addGenerator(.brass, at: Point(300, 600)),
               let preset = BrassPreset.all.first(where: { $0.name == "Braaam" }) {
                brassSession.applyBrassPreset(preset, track: t)
                let brassInspector = InspectorView().environment(brassSession).frame(width: 440, height: 1500)
                    .environment(\.colorScheme, .dark)
                write(brassInspector, to: url.deletingPathExtension().appendingPathExtension("brass.png"))
            }

            // Neue Generatoren: Wavetable und Granular
            for (g, file) in [(Generator.wave, "wave.png"), (.grain, "grain.png"), (.strings, "strings.png"), (.robo, "robo.png")] {
                let synthSession = Session(audio: nil, autosaveURL: nil, project: Project.demo())
                synthSession.removeGenerator(track: 7)
                if let t = synthSession.addGenerator(g, at: Point(300, 600)),
                   let preset = SynthPreset.categories(g).first?.presets.first {
                    synthSession.applySynthPreset(preset, track: t)
                    let inspector = InspectorView().environment(synthSession).frame(width: 440, height: 1500)
                        .environment(\.colorScheme, .dark)
                    write(inspector, to: url.deletingPathExtension().appendingPathExtension(file))
                }
            }

            // Vocoder: Sprache als Stimme, Poly-Synth als Träger
            let vocSession = Session(audio: nil, autosaveURL: nil, project: polySession.project)
            vocSession.addGenerator(.speech, at: Point(120, 300))
            if let talker = vocSession.voices.firstIndex(where: { $0.generator == .speech }),
               case .effect(let slot)? = vocSession.addEffect(.vocoder, at: Point(420, 300)) {
                vocSession.connect(.track(talker), .effect(slot))
                vocSession.connect(.effect(slot), .master)
                vocSession.setVocoderCarrier(slot: slot, .track(6))
                vocSession.select(.node(.effect(slot)))
                vocSession.workspace = .machines
                let vocMachines = ContentView().environment(vocSession).frame(width: 1440, height: 900)
                    .environment(\.colorScheme, .dark)
                write(vocMachines, to: url.deletingPathExtension().appendingPathExtension("vocoder.png"))
            }

            // Sprache: echter Text mit Systemstimme, Wort per Note
            Task { @MainActor in
                let talk = Session(audio: nil, autosaveURL: nil, project: Project.demo())
                talk.removeGenerator(track: 5)
                talk.addGenerator(.speech, at: Point(300, 520))
                if let t = talk.voices.firstIndex(where: { $0.generator == .speech }) {
                    talk.setCursor(track: t)
                    var s = talk.voices[t].speechClip?.settings ?? SpeechSettings()
                    s.text = "Ich bin *NIOnode* | die Maschine, die {IDM} spricht."
                    talk.setSpeechSettings(track: t, s)
                    talk.setSpeechParam(track: t, .mode, SpeechParam.modeValue(2))
                    for _ in 0..<100 where talk.voices[t].speechClip?.isOutdated != false {
                        await talk.speak(track: t)
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    let speech = InspectorView().environment(talk).frame(width: 380, height: 1300)
                        .environment(\.colorScheme, .dark)
                    write(speech, to: url.deletingPathExtension().appendingPathExtension("speech.png"))
                }
                NSApp.terminate(nil)
            }
        }
    }

    /// Zwei Takte synthetischer „Break“: abklingende Rauschstöße in unterschiedlicher Lautstärke.
    @MainActor
    private static func demoSample() -> Sample {
        var rng = SystemRandomNumberGenerator()
        let sr = 44_100.0, frames = 88_200, hit = frames / 16
        let accents: [Float] = [1, 0.2, 0.5, 0.2, 0.9, 0.3, 0.6, 0.2, 1, 0.25, 0.4, 0.7, 0.9, 0.2, 0.5, 0.3]
        let left = (0..<frames).map { i -> Float in
            let k = min(15, i / hit), t = Float(i - k * hit) / Float(hit)
            return accents[k] * exp(-t * 6) * Float.random(in: -1...1, using: &rng)
        }
        return Sample(name: "Break", sampleRate: sr, left: left)
    }

    /// Rendert über ein unsichtbares Fenster mit NSHostingView – so erscheinen auch ScrollView, TextField usw.
    @MainActor
    private static func write<V: View>(_ view: V, to url: URL) {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        window.contentView = nil
    }
}
#endif
