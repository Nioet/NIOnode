import AVFoundation
import DSPCore
import XCTest
@testable import MusikEngine

final class MusikEngineTests: XCTestCase {
    func testParamCountsMatchCore() {
        XCTAssertEqual(TrackParam.allCases.count, Int(MK_TP_COUNT.rawValue))
        XCTAssertEqual(MachineKind.allCases.count, Int(MK_MACHINE_KIND_COUNT.rawValue) - 1)
        for kind in MachineKind.allCases {
            XCTAssertGreaterThan(kind.paramCount, 0)
            for p in kind.params { XCTAssertFalse(kind.label(p).hasPrefix("Parameter"), "\(kind) \(p)") }
        }
    }

    func testEuclid() {
        let e = Generators.euclid(hits: 3, steps: 8)
        XCTAssertEqual(e, [true, false, false, true, false, false, true, false])
        XCTAssertEqual(Generators.euclid(hits: 5, steps: 13).filter { $0 }.count, 5)
        XCTAssertEqual(Generators.euclid(hits: 1, steps: 4, rotate: 1), [false, true, false, false])
        XCTAssertEqual(Generators.euclid(hits: 9, steps: 4).filter { $0 }.count, 4)
    }

    func testMutateStaysInRange() {
        var rng = SystemRandomNumberGenerator()
        var p = Project.demo().patterns[2]
        for _ in 0..<500 { Generators.mutate(&p, amount: 1, using: &rng) }
        XCTAssertEqual(p.cells.count, maxRows)
        for c in p.cells { XCTAssertEqual(c, c.sanitized()) }
    }

    func testProjectRoundTripAndTolerantDecoding() throws {
        let demo = Project.demo()
        XCTAssertEqual(try Project.decode(demo.jsonData()), demo)

        // Fehlende Felder und zu kurze Arrays werden mit Standardwerten aufgefüllt.
        let sparse = try Project.decode(Data(#"{"bpm": 90, "patterns": [{"length": 5}]}"#.utf8))
        XCTAssertEqual(sparse.bpm, 90)
        XCTAssertEqual(sparse.patterns.count, maxTracks)
        XCTAssertEqual(sparse.patterns[0].length, 5)
        XCTAssertEqual(sparse.patterns[0].cells.count, maxRows)
        XCTAssertEqual(sparse.voices.count, maxTracks)
        XCTAssertEqual(sparse.graph.effects.count, 4)
    }

    private func render(_ project: Project, playing: Bool) -> Float {
            let core = CoreHandle(sampleRate: 48_000, seed: 1)
            core.load(project)
            core.setPlaying(playing)
            var l = [Float](repeating: 0, count: 512), r = l
            var peak: Float = 0
            for _ in 0..<200 {
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in
                        core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 512)
                    }
                }
                peak = max(peak, l.map(abs).max()!, r.map(abs).max()!)
                XCTAssertFalse(l.contains { !$0.isFinite })
            }
            return peak
    }

    func testCoreIsSilentWithoutTriggersAndAudibleWithDemo() {
        XCTAssertEqual(render(Project(), playing: true), 0)
        XCTAssertEqual(render(Project.demo(), playing: false), 0)
        let peak = render(Project.demo(), playing: true)
        XCTAssertGreaterThan(peak, 0.05)
        XCTAssertLessThanOrEqual(peak, 1.0)
    }

    func testPlayheadFollowsTrackLength() {
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        var project = Project()
        project.patterns[0].length = 5
        project.patterns[1].length = 16
        core.load(project)
        core.setPlaying(true)
        var l = [Float](repeating: 0, count: 256), r = l
        // 7 Rows bei 120 BPM = 7 * 6000 Samples
        for _ in 0..<(7 * 6000 / 256 + 2) {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 256)
                }
            }
        }
        XCTAssertEqual(core.rowCounter, 7)
        XCTAssertEqual(core.position(track: 0), 7 % 5)
        XCTAssertEqual(core.position(track: 1), 7)
    }

    func testWAVExport() throws {
        let url = try WAVExporter.render(project: .demo(), bars: 1, tailSeconds: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.channelCount, 2)
        XCTAssertEqual(file.fileFormat.sampleRate, 48_000)
        let samplesPerRow: Double = 48_000.0 * 60.0 / 528.0  // 132 BPM, 4 Rows pro Schlag
        let expected = Int((16.0 * samplesPerRow).rounded()) + 24_000
        XCTAssertEqual(Int(file.length), expected)
    }

    func testRoutingDecidesWhatIsHeard() {
        var project = Project.demo()
        project.graph.connections = []
        XCTAssertEqual(render(project, playing: true), 0, "ohne Verbindung zum Master bleibt es still")

        project.graph = Graph(connections: [Connection(.track(0), .master)])
        XCTAssertGreaterThan(render(project, playing: true), 0.05, "Kick direkt am Master ist hörbar")

        project.graph = Graph(connections: [Connection(.track(0), .master, gain: 0)])
        XCTAssertEqual(render(project, playing: true), 0, "Lautstärke 0 auf der Verbindung")
    }

    func testCyclesAreRejected() {
        let g = Graph.standard(sends: [0.5])
        XCTAssertFalse(g.canConnect(.effect(0), .effect(3)), "Stutter → Delay → Stutter wäre ein Kreis")
        XCTAssertFalse(g.canConnect(.master, .effect(0)))
        XCTAssertFalse(g.canConnect(.effect(0), .track(1)))
        XCTAssertFalse(g.canConnect(.track(0), .effect(0)), "doppelt")
        XCTAssertTrue(g.canConnect(.track(0), .master))

        // Der Kern lehnt Kreise ebenfalls ab
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        var cyclic = g
        cyclic.connections.append(Connection(.effect(0), .effect(3)))
        XCTAssertFalse(core.setRouting(cyclic))
        XCTAssertTrue(core.setRouting(g))
    }

    func testLegacyProjectIsMigrated() throws {
        var fx = [Float](repeating: 0, count: 14)
        fx[1] = 0.6   // Stutter-Zufall
        fx[7] = 0.3   // Filter-Cutoff
        fx[12] = 0.5  // Delay-Return
        fx[13] = 0.7  // Master
        var params = [Float](repeating: 0.5, count: 15)
        params[14] = 0.25  // Delay-Send der ersten Spur
        let legacy: [String: Any] = [
            "version": 1, "bpm": 100, "fx": fx,
            "voices": [["name": "Alt", "params": params]],
        ]
        let project = try Project.decode(JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(project.voices[0].name, "Alt")
        XCTAssertEqual(project.voices[0].params.count, TrackParam.allCases.count)
        XCTAssertEqual(project.graph.effect(0)?.params[1], 0.6)
        XCTAssertEqual(project.graph.effect(2)?.params[0], 0.3)
        XCTAssertEqual(project.graph.masterVolume, 0.7)
        let send = project.graph.connections.first { $0.from == .track(0) && $0.to == .effect(3) }
        XCTAssertEqual(send?.gain, 0.25)
        let ret = project.graph.connections.first { $0.from == .effect(3) && $0.to == .effect(0) }
        XCTAssertEqual(ret?.gain, 0.5)
        XCTAssertEqual(project.version, Project.currentVersion)
    }

    @MainActor
    func testSessionMachines() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project())
        let before = session.graph
        let node = session.addEffect(.ringmod, at: Point(500, 500))
        XCTAssertEqual(node, .effect(4))
        XCTAssertTrue(session.connect(.track(2), .effect(4)))
        XCTAssertTrue(session.connect(.effect(4), .master))
        XCTAssertFalse(session.connect(.effect(4), .master), "doppelt")
        session.setConnectionGain(.track(2), .effect(4), 0.5)
        XCTAssertEqual(session.graph.connections.first { $0.to == .effect(4) }?.gain, 0.5)
        session.setEffectParam(slot: 0, 0, 1)  // Hold ist ein Moment-Taster
        XCTAssertEqual(session.graph.effect(0)?.params[0], 0)
        session.removeEffect(slot: 4)
        XCTAssertNil(session.graph.effect(4))
        XCTAssertFalse(session.graph.connections.contains { $0.from == .effect(4) || $0.to == .effect(4) })
        session.undo()
        XCTAssertNotNil(session.graph.effect(4))
        session.undo(); session.undo(); session.undo()
        XCTAssertEqual(session.graph, before)
    }

    @MainActor
    func testSessionUndoRedo() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project())
        session.editCell(track: 0, row: 3) { $0.velocity = 0xC0 }
        session.setLength(track: 0, 7)
        XCTAssertEqual(session.patterns[0].length, 7)
        session.undo()
        XCTAssertEqual(session.patterns[0].length, 16)
        XCTAssertEqual(session.patterns[0].cells[3].velocity, 0xC0)
        session.undo()
        XCTAssertEqual(session.patterns[0].cells[3].velocity, 0)
        session.redo()
        XCTAssertEqual(session.patterns[0].cells[3].velocity, 0xC0)
    }

    // MARK: Slicer

    /// 16 Scheiben à 3000 Frames; Scheibe k ist ein Sinus mit Amplitude (k+1)/16.
    private func testSample() -> Sample {
        var left = [Float]()
        for k in 0..<16 {
            for i in 0..<3000 { left.append(Float(k + 1) / 16 * sin(Float(i) * 2 * .pi * 440 / 48_000)) }
        }
        return Sample(name: "Test", sampleRate: 48_000, left: left)
    }

    private func slicerProject(sync: Bool = false) -> Project {
        var project = Project.demo()
        project.voices[0] = Voice(name: "Slicer", generator: .slicer, sample: testSample())  // neutral, ohne Drive
        project.voices[0][.sync] = sync ? 1 : 0
        project.graph = Graph(connections: [Connection(.track(0), .master)])
        return project
    }

    private func peakOfSlice(_ slice: Int) -> (peak: Float, reported: Int) {
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(slicerProject())
        core.auditionSlice(track: 0, slice: slice)
        var l = [Float](repeating: 0, count: 512), r = l, peak: Float = 0, reported = -1
        for block in 0..<4 {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 512) }
            }
            if block == 0 { reported = core.playingSlice(track: 0) }
            peak = max(peak, l.map(abs).max()!)
        }
        return (peak, reported)
    }

    func testSlicerPlaysTheRightSlice() {
        let quiet = peakOfSlice(1), loud = peakOfSlice(12)
        XCTAssertEqual(quiet.reported, 1)
        XCTAssertEqual(loud.reported, 12)
        XCTAssertGreaterThan(quiet.peak, 0.03)
        XCTAssertGreaterThan(loud.peak, quiet.peak * 4, "Scheibe 12 ist im Testsample viel lauter als Scheibe 1")
    }

    func testSlicerInSequencerAndWithoutSample() {
        var project = slicerProject(sync: true)
        project.patterns[0] = TrackPattern(length: 16, cells: (0..<maxRows).map { _ in Cell(velocity: 0xC0) })
        XCTAssertGreaterThan(render(project, playing: true), 0.05)
        project.voices[0].sample = nil
        XCTAssertEqual(render(project, playing: true), 0, "Slicer ohne Sample bleibt still")
    }

    func testSampleSurvivesSaving() throws {
        let project = slicerProject()
        let decoded = try Project.decode(project.jsonData())
        let a = project.voices[0].sample!, b = try XCTUnwrap(decoded.voices[0].sample)
        XCTAssertEqual(a, b)
        XCTAssertEqual(b.frames, 48_000)
        XCTAssertEqual(b.channels, 1)
        XCTAssertEqual(decoded.voices[0].generator, .slicer)
        XCTAssertEqual(decoded.voices[0][.sync], 0)
        let (l1, _) = a.floatChannels(), (l2, _) = b.floatChannels()
        XCTAssertEqual(l1[4567], l2[4567], accuracy: 1e-6)
    }

    @MainActor
    func testSessionSampleUndo() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project())
        let name = session.voices[2].name
        session.setSample(track: 2, testSample())
        XCTAssertEqual(session.voices[2].generator, .slicer)
        XCTAssertEqual(session.voices[2].name, "Test")
        session.applyPreset(VoicePreset.all[0], track: 2)
        XCTAssertEqual(session.voices[2].generator, .fm)
        XCTAssertNotNil(session.voices[2].sample, "Preset behält das Sample")
        session.undo(); session.undo()
        XCTAssertEqual(session.voices[2].generator, .fm)
        XCTAssertNil(session.voices[2].sample)
        XCTAssertEqual(session.voices[2].name, name)
    }

    // MARK: Song

    func testSongRegionsResolveAndCarve() {
        var song = Song(tracks: [[SongRegion(bar: 0, length: 2, pattern: 0), SongRegion(bar: 2, length: 2, pattern: 1)]])
        let (p, st) = song.resolved(track: 0)
        XCTAssertEqual(Array(p.prefix(6)), [0, 0, 1, 1, -1, -1], "Lücke = still")
        XCTAssertEqual(Array(st.prefix(4)), [0, 0, 2, 2])
        XCTAssertEqual(song.active(track: 0, bar: 3)?.pattern, 1)
        XCTAssertNil(song.active(track: 0, bar: 5))

        // Eine neue Region mitten hinein kürzt bzw. teilt, was darunter liegt
        let long = SongRegion(bar: 10, length: 8, pattern: 0)
        song.place(track: 0, long)
        song.place(track: 0, SongRegion(bar: 13, length: 2, pattern: 1))
        XCTAssertEqual(song.tracks[0].map(\.bar), [0, 2, 10, 13, 15])
        XCTAssertEqual(song.tracks[0].map(\.length), [2, 2, 3, 2, 3])
        XCTAssertEqual(song.tracks[0][2].id, long.id, "linker Teil behält die ID")
        XCTAssertEqual(song.resolved(track: 0).starts[16], 15, "rechter Rest beginnt neu")

        song.patternRemoved(track: 0, index: 0)
        XCTAssertEqual(song.tracks[0].map(\.pattern), [0, 0], "Regionen von Pattern 00 verschwinden, 01 rückt nach")
        XCTAssertEqual(Song().tracks[3].first?.pattern, 0, "Standard: jede Spur spielt Pattern 00")
        XCTAssertEqual(Song().tracks[3].first?.length, 8)
    }

    /// Projekte mit den alten Song-Einträgen (ohne Länge) werden zu Regionen.
    func testLegacySongEntriesBecomeRegions() throws {
        let json = #"{"loopStart": 0, "loopEnd": 12, "tracks": [[{"bar": 0, "pattern": 0}, {"bar": 4, "pattern": 1}, {"bar": 6, "pattern": -1}, {"bar": 8, "pattern": 0}]]}"#
        let song = try JSONDecoder().decode(Song.self, from: Data(json.utf8))
        XCTAssertEqual(song.tracks[0].map(\.bar), [0, 4, 8])
        XCTAssertEqual(song.tracks[0].map(\.length), [4, 2, 4])
        let back = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(song))
        XCTAssertEqual(back, song)
    }

    /// Takt 1 spielt das leere Pattern 00, Takt 2 das volle Pattern 01.
    func testSongSwitchesPatternsOnTheBar() {
        var project = Project(bpm: 120)
        project.voices[0] = Voice(name: "K")
        let full = TrackPattern(length: 16, cells: (0..<maxRows).map { _ in Cell(velocity: 0xC0) })
        project.banks[0] = [TrackPattern(), full]
        var tracks = (0..<maxTracks).map { _ in [SongRegion]() }
        tracks[0] = [SongRegion(bar: 0, length: 1, pattern: 0), SongRegion(bar: 1, length: 1, pattern: 1)]
        project.song = Song(tracks: tracks, loopStart: 0, loopEnd: 2)
        project.playMode = .song
        project.graph = Graph(connections: [Connection(.track(0), .master)])

        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var l = [Float](repeating: 0, count: 480), r = l
        func renderPeak(seconds: Double) -> Float {
            var peak: Float = 0
            for _ in 0..<Int(seconds * 100) {
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
                }
                peak = max(peak, l.map(abs).max()!)
            }
            return peak
        }
        XCTAssertEqual(renderPeak(seconds: 1.9), 0, "Takt 1: leeres Pattern")
        XCTAssertGreaterThan(renderPeak(seconds: 1.5), 0.05, "Takt 2: volles Pattern")
        XCTAssertEqual(core.playingPattern(track: 0), 1)
        XCTAssertEqual(core.playingPattern(track: 3), -1, "gestoppte Spur")
        XCTAssertEqual(Int(core.songRow) / 16, 1)
    }

    func testVersion2ProjectBecomesBanks() throws {
        let json = #"{"version": 2, "bpm": 100, "patterns": [{"length": 5}, {"length": 7}]}"#
        let project = try Project.decode(Data(json.utf8))
        XCTAssertEqual(project.banks[1].count, 1)
        XCTAssertEqual(project.banks[1][0].length, 7)
        XCTAssertEqual(project.song.tracks[0].map(\.pattern), [0])
        XCTAssertEqual(project.playMode, .loop)

        var changed = project
        changed.banks[2].append(TrackPattern(length: 3))
        changed.editPatterns[2] = 1
        changed.song.place(track: 2, SongRegion(bar: 4, length: 2, pattern: 1))
        changed.playMode = .song
        let back = try Project.decode(changed.jsonData())
        XCTAssertEqual(back, changed)
        XCTAssertEqual(back.patterns[2].length, 3, "patterns = gerade bearbeitete Patterns")
    }

    @MainActor
    func testSessionPatternBankAndSong() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project())
        session.editCell(track: 1, row: 0) { $0.velocity = 0x80 }
        XCTAssertEqual(session.duplicatePattern(track: 1), 1)
        XCTAssertEqual(session.patterns[1].cells[0].velocity, 0x80, "Kopie")
        session.newPattern(track: 1)
        XCTAssertEqual(session.editPatterns[1], 2)
        XCTAssertFalse(session.patterns[1].cells[0].hasTrigger, "neu = leer")
        let id = session.addRegion(track: 1, bar: 4, length: 2, pattern: 2)!
        XCTAssertNil(session.addRegion(track: 1, bar: 8, pattern: 9), "gibt es nicht")
        XCTAssertEqual(session.songSelection?.id, id)
        session.selectPattern(track: 1, 1)
        session.deletePattern(track: 1)
        XCTAssertEqual(session.banks[1].count, 2)
        XCTAssertEqual(session.song.region(track: 1, at: 4)?.pattern, 1, "Nummern rücken nach")
        session.undo()
        XCTAssertEqual(session.banks[1].count, 3)
        XCTAssertEqual(session.song.region(track: 1, at: 4)?.pattern, 2)
    }

    @MainActor
    func testSessionMovesAndCopiesRegions() {
        var project = Project()
        project.banks[0][0].cells[0].velocity = 0xAA
        let session = Session(audio: nil, autosaveURL: nil, project: project)
        let id = session.song.tracks[0][0].id
        session.resizeRegion(track: 0, id: id, length: 2)
        XCTAssertEqual(session.song.tracks[0].map(\.length), [2])

        // Kopie mit ⌥ nach Takt 4
        let copy = session.moveRegion(track: 0, id: id, toTrack: 0, bar: 4, copy: true)!
        XCTAssertNotEqual(copy, id)
        XCTAssertEqual(session.song.tracks[0].map(\.bar), [0, 4])

        // Auf eine andere Spur ziehen: Pattern wird dorthin kopiert, ein einziger Undo-Schritt
        let bankBefore = session.banks[3].count
        let moved = session.moveRegion(track: 0, id: copy, toTrack: 3, bar: 6)!
        XCTAssertEqual(session.song.tracks[0].map(\.bar), [0])
        let region = session.song.region(track: 3, id: moved)!
        XCTAssertEqual(region.bar, 6)
        XCTAssertEqual(session.banks[3].count, bankBefore + 1)
        XCTAssertEqual(session.banks[3][region.pattern].cells[0].velocity, 0xAA)
        session.undo()
        XCTAssertEqual(session.banks[3].count, bankBefore)
        XCTAssertEqual(session.song.tracks[0].map(\.bar), [0, 4])

        // Duplizieren + eigenes Pattern
        let dup = session.duplicateRegion(track: 0, id: id)!
        XCTAssertEqual(session.song.region(track: 0, id: dup)?.bar, 2)
        let unique = session.makeRegionUnique(track: 0, id: dup)!
        XCTAssertEqual(session.song.region(track: 0, id: dup)?.pattern, unique)
        session.deleteRegion(track: 0, id: dup)
        XCTAssertNil(session.songSelection)
        XCTAssertNil(session.song.region(track: 0, id: dup))
    }

    // MARK: Bass-Synth

    /// Rendert eine Note und misst die Grundfrequenz per Autokorrelation.
    private func renderBass(pitch: Int, preset: String, seconds: Double = 0.4, sub: Float? = nil,
                            hold: Bool = false, effect: EffectMachine? = nil,
                            during: ((Int, CoreHandle) -> Void)? = nil) -> [Float] {
        var project = Project(bpm: 120)
        var voice = Voice(name: "B", generator: .bass, bass: BassPreset.all.first { $0.name == preset }!.values)
        if let sub { voice[.sub] = sub }
        if hold { voice[BassParam.length] = 1 }
        voice[.level] = 0.8
        voice[TrackParam.pan] = 0.5
        project.voices[0] = voice
        var pattern = TrackPattern(length: 64)
        pattern.cells[0] = Cell(velocity: 0xC0, pitch: pitch)
        project.banks[0] = [pattern]
        if let effect {
            project.graph = Graph(effects: [effect], connections: [Connection(.track(0), .effect(0)), Connection(.effect(0), .master)])
        } else {
            project.graph = Graph(connections: [Connection(.track(0), .master)])
        }
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var out: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        for step in 0..<Int(seconds * 100) {
            during?(step, core)
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            out += l
        }
        return out
    }

    private func fundamental(_ x: [Float], from start: Int, count: Int) -> Double {
        let seg = Array(x[start..<(start + count)])
        let acf = (0...1200).map { lag -> Float in
            var sum: Float = 0
            for i in 0..<(count - 1200) { sum += seg[i] * seg[i + lag] }
            return sum
        }
        // Erst nach dem ersten negativen Wert suchen, sonst gewinnt die Umgebung von Lag 0
        guard let firstNegative = acf.firstIndex(where: { $0 < 0 }) else { return 0 }
        let best = (firstNegative...1200).max { acf[$0] < acf[$1] }!
        return 48_000 / Double(best)
    }

    func testBassSynthPlaysTheNote() {
        // C-3 (Tonhöhe +12) = 130.8 Hz, A-3 (+21) = 220 Hz
        let c3 = renderBass(pitch: 12, preset: "Sub-Bass", sub: 0)
        XCTAssertGreaterThan(c3.map(abs).max()!, 0.05, "Bass klingt")
        XCTAssertEqual(fundamental(c3, from: 4_800, count: 4_800), 130.8, accuracy: 3)
        let a3 = renderBass(pitch: 21, preset: "Sub-Bass", sub: 0)
        XCTAssertEqual(fundamental(a3, from: 4_800, count: 4_800), 220, accuracy: 4)
        // Mit Sub-Oszillator liegt die tiefste Periode eine Oktave darunter
        let withSub = renderBass(pitch: 21, preset: "Sub-Bass", sub: 1)
        XCTAssertEqual(fundamental(withSub, from: 4_800, count: 4_800), 110, accuracy: 3)
    }

    func testBassNoteEndsAfterItsLength() {
        // Pluck: Notenlänge 1/32, kein Sustain → nach 0.3 s still
        let x = renderBass(pitch: 0, preset: "Pluck", seconds: 0.5)
        XCTAssertGreaterThan(x[0..<4_800].map(abs).max()!, 0.02)
        XCTAssertLessThan(x[(x.count - 4_800)...].map(abs).max()!, 0.001, "Note ist verklungen")
    }

    func testMutingSilencesAHeldBassNote() {
        // Gehaltene Note (Länge = halten), nach 0.2 s stumm: spätestens 10 ms später still – auch beim Wiedereinschalten
        let x = renderBass(pitch: 0, preset: "Reese", seconds: 0.6, hold: true) { step, core in
            if step == 20 { core.setActive(track: 0, active: false) }
            if step == 40 { core.setActive(track: 0, active: true) }
        }
        XCTAssertGreaterThan(x[9_000..<9_600].map(abs).max()!, 0.02, "klingt vor dem Stummschalten")
        XCTAssertLessThan(x[10_080..<19_200].map(abs).max()!, 1e-6, "stumm")
        XCTAssertLessThan(x[19_680...].map(abs).max()!, 1e-6, "Note ist beendet, kommt nicht zurück")
    }

    func testStopSilencesHeldNotesAndReverbTails() {
        let x = renderBass(pitch: 0, preset: "Reese", seconds: 0.5, hold: true) { step, core in
            if step == 20 { core.setPlaying(false) }
        }
        XCTAssertGreaterThan(x[9_000..<9_600].map(abs).max()!, 0.02)
        XCTAssertLessThan(x[10_200...].map(abs).max()!, 1e-6, "nach Stopp still")
        // Eingefrorener Hall: nach Stopp ebenfalls leer
        let env = reverbEnvelope([1, 1, 0, 0, 0, 1, 0, 1], seconds: 1.5, stopAt: 8)
        XCTAssertLessThan(env[10...].max()!, 1e-6, "Hallfahne nach Stopp geleert")
    }

    func testBassVoiceSurvivesSavingAndOldVoicesGetDefaults() throws {
        var project = Project()
        project.voices[2] = Voice(name: "Acid", generator: .bass, bass: BassPreset.all[0].values)
        let back = try Project.decode(project.jsonData())
        XCTAssertEqual(back.voices[2].generator, .bass)
        XCTAssertEqual(back.voices[2].bass, BassPreset.all[0].values)
        let old = try JSONDecoder().decode(Voice.self, from: Data(#"{"name": "K"}"#.utf8))
        XCTAssertEqual(old.bass, BassParam.defaults)
    }

    @MainActor
    func testSessionBassPresetRenamesDefaultTrack() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        session.applyBassPreset(BassPreset.all[0], track: 7)
        XCTAssertEqual(session.voices[7].generator, .bass)
        XCTAssertEqual(session.voices[7].name, "Acid")
        session.setBassParam(track: 7, .cutoff, 0.9)
        XCTAssertEqual(session.voices[7][BassParam.cutoff], 0.9)
        session.undo()
        XCTAssertEqual(session.voices[7].generator, .fm)
    }

    // MARK: Hall

    /// Ein Schlag durch den Hall (nur Wet); liefert die Spitzenpegel je 100 ms.
    private func reverbEnvelope(_ params: [Float], seconds: Double,
                                change: (at: Int, param: Int, value: Float)? = nil, stopAt: Int? = nil) -> [Float] {
        var project = Project(bpm: 120)
        project.voices[0] = Voice(preset: VoicePreset.named("Click"))
        var pattern = TrackPattern(length: 64)
        pattern.cells[0] = Cell(velocity: 0xFF)
        project.banks[0] = [pattern]
        let reverb = EffectMachine(id: 0, kind: .reverb, params: params, position: Point(0, 0))
        project.graph = Graph(effects: [reverb], connections: [Connection(.track(0), .effect(0)), Connection(.effect(0), .master)])
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var l = [Float](repeating: 0, count: 4_800), r = l
        var env: [Float] = []
        for step in 0..<Int(seconds * 10) {
            if let change, change.at == step { core.setEffectParam(slot: 0, change.param, change.value) }
            if stopAt == step { core.setPlaying(false) }
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 4_800) }
            }
            env.append(max(l.map(abs).max()!, r.map(abs).max()!))
        }
        return env
    }

    func testReverbTailDecays() {
        // Größe 1.0, Nachhall ≈ 1 s, nur Wet; 64 Rows bei 120 BPM = 8 s bis zum nächsten Schlag
        let decay1s = Float(log(5.0) / log(100.0))
        let env = reverbEnvelope([0.5, decay1s, 0.35, 0, 0.5, 0.3, 0, 1], seconds: 3)
        XCTAssertGreaterThan(env[1...3].max()!, 0.01, "Hallfahne nach dem Schlag")
        XCTAssertLessThan(env[25...].max()!, env[1...3].max()! * 0.01, "nach 2.5 s fast verklungen (> 40 dB)")
        XCTAssertTrue(env.allSatisfy(\.isFinite))
    }

    func testReverbFreezeHoldsAndStaysStable() {
        // Größte Größe, langer Hall, nach 0.3 s eingefroren, keine Dämpfung: darf weder verschwinden noch explodieren
        let env = reverbEnvelope([1, 0.9, 0, 0, 0, 1, 0, 1], seconds: 6, change: (at: 3, param: 1, value: 1))
        let early = env[3...8].max()!, late = env[50...].max()!
        XCTAssertGreaterThan(early, 0.005)
        XCTAssertGreaterThan(late, early * 0.3, "Freeze hält die Fläche")
        XCTAssertLessThan(late, 1.0, "bleibt stabil")
        XCTAssertTrue(env.allSatisfy(\.isFinite))
    }

    // MARK: Snare-Paket

    /// FM-Drum mit Schlägen auf Row 0, 4 und 8; liefert je Schlag die ersten 40 ms.
    private func renderHits(variation: Float = 0, lockRow4: Bool = false, glitchRow4: Int = 0,
                            effect: EffectMachine? = nil, configure: (inout Voice) -> Void = { _ in }) -> [[Float]] {
        var project = Project(bpm: 120)
        var voice = Voice(name: "S", variation: variation)
        voice[TrackParam.noise] = 0
        voice[TrackParam.decay] = 0.15
        voice[TrackParam.pan] = 0.5
        configure(&voice)
        project.voices[0] = voice
        var pattern = TrackPattern(length: 16)
        for row in [0, 4, 8] { pattern.cells[row] = Cell(velocity: 0xC0) }
        if lockRow4 { pattern.cells[4].locks = [ParamLock(param: TrackParam.tune.rawValue, value: 0.95)] }
        pattern.cells[4].glitch = glitchRow4
        project.banks[0] = [pattern]
        if let effect {
            project.graph = Graph(effects: [effect], connections: [Connection(.track(0), .effect(0)), Connection(.effect(0), .master)])
        } else {
            project.graph = Graph(connections: [Connection(.track(0), .master)])
        }
        let core = CoreHandle(sampleRate: 48_000, seed: 3)
        core.load(project)
        core.setPlaying(true)
        var out: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        for _ in 0..<130 {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            out += l
        }
        // Erster Schlag startet nach 64 Samples Vorlauf
        return [0, 4, 8].map { row in Array(out[(64 + row * 6_000)..<(64 + row * 6_000 + 1_920)]) }
    }

    private func difference(_ a: [Float], _ b: [Float]) -> Float {
        zip(a, b).map { abs($0 - $1) }.max() ?? 0
    }

    func testStepLockChangesOnlyItsOwnHit() {
        let plain = renderHits()
        XCTAssertLessThan(difference(plain[0], plain[2]), 1e-4, "ohne Zufall klingen alle Schläge gleich")
        let locked = renderHits(lockRow4: true)
        XCTAssertGreaterThan(difference(locked[1], plain[1]), 0.05, "Schritt-Wert verändert Schlag 2")
        XCTAssertLessThan(difference(locked[2], plain[2]), 1e-4, "danach wieder die Grundwerte")
        XCTAssertLessThan(difference(locked[0], plain[0]), 1e-4)
    }

    func testVariationMakesEveryHitDifferent() {
        let hits = renderHits(variation: 0.8)
        XCTAssertGreaterThan(difference(hits[0], hits[1]), 0.02)
        XCTAssertGreaterThan(difference(hits[1], hits[2]), 0.02)
        XCTAssertTrue(hits.joined().allSatisfy(\.isFinite))
    }

    func testVariationKeepsTheBasePitch() {
        // Ohne Sweep und FM bestimmt nur die Grundtonhöhe die Nulldurchgänge (316 Hz)
        let hits = renderHits(variation: 0.8) { v in
            v[TrackParam.tune] = 0.6
            v[TrackParam.pitchEnv] = 0
            v[TrackParam.fmAmount] = 0
            v[TrackParam.fmRatio] = log(4) / log(64)  // Verhältnis 1: FM bleibt harmonisch
            v[TrackParam.decay] = 0.6
        }
        // Geglättet (Variation darf Rauschen beimischen), dann Vorzeichenwechsel zählen
        let crossings = hits.map { h -> Int in
            let smooth = (960..<h.count - 24).map { i in h[i..<(i + 24)].reduce(0, +) / 24 }
            return zip(smooth.dropLast(), smooth.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        }
        XCTAssertLessThanOrEqual(crossings.max()! - crossings.min()!, 4, "Kick eiert nicht: \(crossings)")
    }

    func testStepGlitchChangesOnlyItsStep() {
        let plain = renderHits()
        for g in StepGlitch.allCases {
            let hits = renderHits(glitchRow4: g.rawValue)
            XCTAssertLessThan(difference(hits[0], plain[0]), 1e-4, "\(g.name): vorher unverändert")
            XCTAssertLessThan(difference(hits[2], plain[2]), 1e-4, "\(g.name): danach wieder normal")
            XCTAssertGreaterThan(difference(hits[1], plain[1]), 0.02, "\(g.name) verändert seinen Schritt")
            XCTAssertLessThan(hits.joined().map(abs).max()!, 1.5)
            XCTAssertTrue(hits.joined().allSatisfy(\.isFinite))
        }
        // Glitch übersteht Speichern und Laden
        var cell = Cell(velocity: 0xC0)
        cell.glitch = StepGlitch.reverse.rawValue
        let back = try! JSONDecoder().decode(Cell.self, from: JSONEncoder().encode(cell))
        XCTAssertEqual(back.glitch, StepGlitch.reverse.rawValue)
    }

    func testDistortionsColorTheSoundAndStayBounded() {
        let plain = renderHits()
        for kind in [MachineKind.fuzz, .fold, .tube] {
            let machine = EffectMachine(id: 0, kind: kind, params: kind.defaults, position: Point(0, 0))
            let hits = renderHits(effect: machine)
            XCTAssertGreaterThan(difference(hits[0], plain[0]), 0.05, "\(kind.name) verändert den Klang")
            XCTAssertGreaterThan(hits[0].map(abs).max()!, 0.05, "\(kind.name) ist hörbar")
            XCTAssertLessThan(hits.joined().map(abs).max()!, 1.0)
            XCTAssertTrue(hits.joined().allSatisfy(\.isFinite))
        }
    }

    @MainActor
    func testBerlinKitBecomesOneGroupWithGroove() {
        var project = Project()
        for t in 2..<maxTracks { project.voices[t].enabled = false }
        let session = Session(audio: nil, autosaveURL: nil, project: project)
        let made = session.addKit(.berlin, at: Point(100, 100))
        XCTAssertEqual(made.count, DrumKit.berlin.parts.count)
        XCTAssertEqual(session.voices[made[0]].name, "Berlin Kick")
        XCTAssertEqual(session.trackGroups.last?.name, "Berlin")
        XCTAssertEqual(Set(session.trackGroups.last?.tracks ?? []), Set(made))
        XCTAssertEqual(session.patterns[made[0]].cells.prefix(16).filter(\.hasTrigger).count, 4, "Kick auf jedem Viertel")
        session.undo()
        XCTAssertFalse(session.voices[made[0]].enabled, "ein Rückgängig-Schritt")
        XCTAssertEqual(VoicePreset.berlin.map(\.name).count, Set(VoicePreset.berlin.map(\.name)).count)
    }

    func testResonatorRingsAndStaysStable() {
        // Nur Wet, langer Ausklang: nach 30 ms Schlag klingt der Resonator weiter
        let machine = EffectMachine(id: 0, kind: .resonator, params: [0.45, 1, 0.9, 0.8, 0, 1], position: Point(0, 0))
        let hits = renderHits(effect: machine)
        let head = hits[0][0..<480].map(abs).max()!, tail = hits[0][1_440...].map(abs).max()!
        XCTAssertGreaterThan(head, 0.01)
        XCTAssertGreaterThan(tail, 0.005, "klingt nach")
        XCTAssertLessThan(hits.joined().map(abs).max()!, 1.0)
        XCTAssertTrue(hits.joined().allSatisfy(\.isFinite))
    }

    // MARK: Vocoder

    /// Spur 0 = Stimme (gehaltener Acid-Bass, A-3) durch den Vocoder; Spur 1 = Bass auf C-3, nur als möglicher Träger
    private func renderVocoder(carrier: VocoderCarrier, modulator: Bool = true, carrierTrack: Bool = true,
                               dry: Float = 0, sibilance: Float = 0) -> [Float] {
        var project = Project(bpm: 120)
        for t in 0..<2 {
            var voice = Voice(name: "B\(t)", generator: .bass, bass: BassPreset.all.first { $0.name == "Acid" }!.values)
            voice[BassParam.length] = 1
            voice[.level] = 0.8
            voice[TrackParam.pan] = 0.5
            project.voices[t] = voice
        }
        var stimme = TrackPattern(length: 64), traeger = TrackPattern(length: 64)
        if modulator { stimme.cells[0] = Cell(velocity: 0xC0, pitch: 21) }
        if carrierTrack { traeger.cells[0] = Cell(velocity: 0xC0, pitch: 12) }
        project.banks[0] = [stimme]
        project.banks[1] = [traeger]
        var params = MachineKind.vocoder.defaults
        params[0] = carrier.value
        params[1] = (24 + 0.5) / 49  // C-3 (MIDI 48)
        params[5] = sibilance
        params[6] = dry
        let vocoder = EffectMachine(id: 0, kind: .vocoder, params: params, position: Point(0, 0))
        // Spur 1 hängt an keinem Kabel – hörbar nur über den Vocoder
        project.graph = Graph(effects: [vocoder], connections: [Connection(.track(0), .effect(0)), Connection(.effect(0), .master)])
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var out: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        for _ in 0..<40 {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            out += l
        }
        return out
    }

    /// Normierte Autokorrelation bei der Periode von `hz` (1 = wiederholt sich genau so)
    private func periodicity(_ x: [Float], hz: Double, from start: Int = 7_200, count: Int = 4_800) -> Float {
        let lag = Int((48_000 / hz).rounded())
        var sum: Float = 0, a: Float = 0, b: Float = 0
        for i in start..<(start + count) {
            sum += x[i] * x[i + lag]
            a += x[i] * x[i]
            b += x[i + lag] * x[i + lag]
        }
        return sum / max(1e-12, (a * b).squareRoot())
    }

    func testVocoderSpeaksWithTheCarriersPitch() {
        for carrier in [VocoderCarrier.saw, .pulse] {
            let x = renderVocoder(carrier: carrier)
            let peak = x[4_800...].map(abs).max()!
            XCTAssertGreaterThan(peak, 0.03, "\(carrier.name) klingt")
            XCTAssertLessThan(peak, 1.0)
            XCTAssertTrue(x.allSatisfy(\.isFinite))
            // Tonhöhe kommt vom Träger (C-3), nicht von der Stimme (A-3 = 220 Hz)
            XCTAssertGreaterThan(periodicity(x, hz: 130.81), 0.9, carrier.name)
            XCTAssertLessThan(periodicity(x, hz: 220), 0.5, carrier.name)
        }
        let noise = renderVocoder(carrier: .noise)
        XCTAssertGreaterThan(noise[4_800...].map(abs).max()!, 0.02, "Rauschen flüstert")
    }

    func testVocoderUsesATrackAsCarrier() {
        let x = renderVocoder(carrier: .track(1))
        XCTAssertGreaterThan(x[4_800...].map(abs).max()!, 0.03, "Spur 1 als Träger klingt")
        XCTAssertGreaterThan(periodicity(x, hz: 130.81), 0.9)
        XCTAssertLessThan(periodicity(x, hz: 220), 0.5)
        // Ohne Ton auf der Träger-Spur bleibt der Vocoder still
        let silentCarrier = renderVocoder(carrier: .track(1), carrierTrack: false)
        XCTAssertLessThan(silentCarrier.map(abs).max()!, 1e-3)
    }

    func testVocoderIsSilentWithoutVoiceAndPassesDry() {
        let x = renderVocoder(carrier: .saw, modulator: false)
        XCTAssertLessThan(x.map(abs).max()!, 1e-3, "ohne Stimme kein Ton")
        let dryOnly = renderVocoder(carrier: .saw, dry: 1)
        XCTAssertGreaterThan(dryOnly.map(abs).max()!, renderVocoder(carrier: .saw).map(abs).max()! * 0.5)
        XCTAssertEqual(VocoderCarrier(index: VocoderCarrier.track(5).index), .track(5))
        XCTAssertEqual(MachineKind.vocoder.display(0, VocoderCarrier.noise.value), "Rauschen")
        XCTAssertEqual(MachineKind.vocoder.display(1, (24 + 0.5) / 49), "C-3")
        XCTAssertEqual(MachineKind.vocoder.paramCount, 8)
    }

    // MARK: Blech

    private func renderBrass(_ preset: String, pitch: Int = 0, velocity: Int = 0xC0, seconds: Double = 0.6,
                             change: ((inout Voice) -> Void)? = nil) -> [Float] {
        var project = Project(bpm: 120)
        var voice = Voice(name: "Blech", generator: .brass, brass: BrassPreset.all.first { $0.name == preset }!.values)
        voice[TrackParam.pan] = 0.5
        change?(&voice)
        project.voices[0] = voice
        var pattern = TrackPattern(length: 64)
        pattern.cells[0] = Cell(velocity: velocity, pitch: pitch)
        project.banks[0] = [pattern]
        project.graph = Graph(connections: [Connection(.track(0), .master)])
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var out: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        for _ in 0..<Int(seconds * 100) {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            out += l
        }
        return out
    }

    /// Eine Spur mit einem Schlag auf Row 0 rendern (linker Kanal)
    private func renderVoice(_ voice: Voice, pitch: Int = 0, seconds: Double = 0.5,
                             project configure: ((inout Project) -> Void)? = nil) -> [Float] {
        var project = Project(bpm: 120)
        var v = voice
        v[TrackParam.pan] = 0.5
        project.voices[0] = v
        var pattern = TrackPattern(length: 64)
        pattern.cells[0] = Cell(velocity: 0xC0, pitch: pitch)
        project.banks[0] = [pattern]
        project.graph = Graph(connections: [Connection(.track(0), .master)])
        configure?(&project)
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var out: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        for _ in 0..<Int(seconds * 100) {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            out += l
        }
        return out
    }

    /// Hüllkurve in Fenstern von 1 ms
    private func envelope(_ x: [Float], from: Int = 0, count: Int) -> [Float] {
        (0..<count).map { w in
            let a = from + w * 48
            return x[a..<min(x.count, a + 48)].map(abs).max() ?? 0
        }
    }

    func testClapComesInBursts() {
        func peaks(_ preset: String) -> Int {
            let env = envelope(renderVoice(Voice(preset: VoicePreset.named(preset)), seconds: 0.2), count: 60)
            var n = 0
            for i in 1..<(env.count - 1) where env[i] > env[i - 1] * 1.3 && env[i] >= env[i + 1] && env[i] > 0.05 { n += 1 }
            return n
        }
        XCTAssertGreaterThanOrEqual(peaks("Clap"), 3, "drei Stöße")
        XCTAssertLessThanOrEqual(peaks("Snare"), 1)
    }

    func testCymbalsRingAndWavesMoveTheFilter() {
        let crash = renderVoice(Voice(preset: VoicePreset.named("Crash")), seconds: 1.2)
        let rms: (ArraySlice<Float>) -> Float = { x in (x.map { $0 * $0 }.reduce(0, +) / Float(max(1, x.count))).squareRoot() }
        XCTAssertGreaterThan(rms(crash[0..<4800]), 0.02)
        XCTAssertGreaterThan(rms(crash[38_400..<43_200]), rms(crash[0..<4800]) * 0.03, "Becken klingt nach 0,8 s noch")
        XCTAssertGreaterThan(brightness(crash[0..<4800]), 0.5, "hell und metallisch")
        // Wellen: Helligkeit schwankt im Takt (1/4 = 0,5 s bei 120 BPM)
        let wobble = BassPreset.all.first { $0.name == "Wobble" }!
        let moving = renderVoice(Voice(name: "W", generator: .bass, bass: wobble.values), pitch: 12, seconds: 1.0)
        var still = wobble.values
        still[BassParam.waves.rawValue] = 0
        let flat = renderVoice(Voice(name: "W", generator: .bass, bass: still), pitch: 12, seconds: 1.0)
        let windows = stride(from: 4800, to: 43_200, by: 2400)
        let b = windows.map { brightness(moving[$0..<($0 + 2400)]) }, f = windows.map { brightness(flat[$0..<($0 + 2400)]) }
        XCTAssertGreaterThan(b.max()! / b.min()!, 2, "Filter öffnet und schließt sich")
        XCTAssertGreaterThan(b.max()! / b.min()!, 1.5 * f.max()! / f.min()!, "deutlich mehr Bewegung als ohne Wellen")
    }

    func testChannelVolumeAndTempoChanges() {
        let kick = Voice(preset: VoicePreset.named("Kick"))
        let loud = renderVoice(kick, seconds: 0.2).map(abs).max()!
        var quiet = kick
        quiet.volume = 0
        XCTAssertLessThan(renderVoice(quiet, seconds: 0.2).map(abs).max()!, 1e-5, "Kanal auf null = still")
        quiet.volume = 1
        XCTAssertGreaterThan(renderVoice(quiet, seconds: 0.2).map(abs).max()!, loud * 1.2, "voll = lauter")
        // Tempo-Verlauf: ab Takt 1 doppelt so schnell → nach 3 s im Song weiter als ohne
        func songRow(tempo: Bool) -> Int64 {
            var project = Project(bpm: 120)
            var song = Song(loopStart: 0, loopEnd: 16)
            if tempo { song.setTempo(bar: 1, bpm: 240) }
            project.song = song
            project.playMode = .song
            let core = CoreHandle(sampleRate: 48_000, seed: 1)
            core.load(project)
            core.setPlaying(true)
            var l = [Float](repeating: 0, count: 480), r = l
            for _ in 0..<300 {
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
                }
            }
            return core.songRow
        }
        let plain = songRow(tempo: false), faster = songRow(tempo: true)
        XCTAssertEqual(Double(plain), 24, accuracy: 1.5, "120 BPM: 8 Rows je Sekunde")
        XCTAssertEqual(Double(faster), 16 + 16, accuracy: 1.5, "Takt 0 in 2 s, dann 16 Rows je Sekunde")
        // Tempo wird gespeichert
        var song = Song()
        song.setTempo(bar: 4, bpm: 90)
        let back = try! JSONDecoder().decode(Song.self, from: JSONEncoder().encode(song))
        XCTAssertEqual(back.tempo, [TempoMark(bar: 4, bpm: 90)])
        XCTAssertEqual(back.tempo(at: 3), nil)
        XCTAssertEqual(back.tempo(at: 9), 90)
    }

    @MainActor func testEmptyNameGetsAutomaticNameAndDeletedEffectIsBridged() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        session.rename(track: 0, "")
        session.finishRename(track: 0)
        XCTAssertFalse(session.voices[0].name.isEmpty)
        XCTAssertEqual(session.voices[0].name, Generator.fm.defaultName)
        XCTAssertFalse(session.voices[0].customName)
        // Spur → Effekt → Master: Effekt löschen lässt Spur → Master stehen
        session.removeGenerator(track: 1)
        let t = session.addGenerator(.bass, at: Point(0, 0))!
        let fx = session.addEffect(.drive, at: Point(300, 0))!
        session.graph.outputs(of: .track(t)).forEach { session.disconnect(.track(t), $0.to) }
        XCTAssertTrue(session.connect(.track(t), fx, gain: 0.6))
        XCTAssertTrue(session.connect(fx, .master))
        guard case .effect(let slot) = fx else { return XCTFail() }
        session.removeEffect(slot: slot)
        XCTAssertEqual(session.graph.outputs(of: .track(t)).map(\.to), [.master])
        XCTAssertEqual(session.graph.outputs(of: .track(t)).first?.gain ?? 0, 0.6, accuracy: 1e-6)
    }

    /// Helligkeit: Anteil der Änderung von Sample zu Sample (viele Obertöne = großer Anteil)
    private func brightness(_ x: ArraySlice<Float>) -> Float {
        var d: Float = 0, e: Float = 0
        var prev = x.first ?? 0
        for v in x { d += (v - prev) * (v - prev); e += v * v; prev = v }
        return (d / max(e, 1e-12)).squareRoot()
    }

    func testBrassPresetsSoundInTuneAndStayInRange() {
        for preset in BrassPreset.all {
            let x = renderBrass(preset.name)
            let peak = x.map(abs).max()!
            XCTAssertGreaterThan(peak, 0.03, "\(preset.name) klingt")
            XCTAssertLessThan(peak, 1.2, preset.name)
            XCTAssertTrue(x.allSatisfy(\.isFinite), preset.name)
        }
        // Posaune ohne Vibrato/Rutsch auf C-3 (Tonhöhe 0, Oktave 0)
        let pos = renderBrass("Posaune") { $0[BrassParam.vibrato] = 0; $0[BrassParam.lip] = 0 }
        XCTAssertGreaterThan(periodicity(pos, hz: 130.81, from: 14_400, count: 4_800), 0.9)
    }

    func testBrassGetsBrighterWhenPlayedLouder() {
        let soft = renderBrass("Posaune", velocity: 0x30) { $0[BrassParam.dynamic] = 1 }
        let loud = renderBrass("Posaune", velocity: 0xFF) { $0[BrassParam.dynamic] = 1 }
        XCTAssertGreaterThan(brightness(loud[14_400..<24_000]), brightness(soft[14_400..<24_000]) * 1.3,
                             "laut angeblasen schmettert es")
    }

    func testBraaamDepthAddsLowerOctaves() {
        let plain = renderBrass("Posaune") { $0[BrassParam.vibrato] = 0; $0[BrassParam.lip] = 0 }
        let deep = renderBrass("Posaune") {
            $0[BrassParam.vibrato] = 0; $0[BrassParam.lip] = 0; $0[BrassParam.depth] = 0.5
        }
        // Mit Sub-Oktave wiederholt sich die Welle erst nach der doppelten Periode
        XCTAssertLessThan(periodicity(deep, hz: 130.81, from: 14_400, count: 4_800), periodicity(plain, hz: 130.81, from: 14_400, count: 4_800) - 0.1)
        XCTAssertGreaterThan(periodicity(deep, hz: 65.41, from: 14_400, count: 4_800), 0.85)
        // Braaam: schwillt an
        let braaam = renderBrass("Braaam", seconds: 1)
        XCTAssertGreaterThan(braaam[9_600..<14_400].map(abs).max()!, braaam[0..<1_200].map(abs).max()! * 2)
    }

    func testBrassVoiceSurvivesSaving() throws {
        var project = Project()
        project.voices[3] = Voice(name: "Braaam", generator: .brass, brass: BrassPreset.all.last!.values)
        let back = try Project.decode(project.jsonData())
        XCTAssertEqual(back.voices[3].generator, .brass)
        XCTAssertEqual(back.voices[3].brass, BrassPreset.all.last!.values)
        XCTAssertEqual(try JSONDecoder().decode(Voice.self, from: Data(#"{"name": "K"}"#.utf8)).brass, BrassParam.defaults)
    }

    // MARK: Platz machen

    func testMovedRegionPushesNeighboursAsideInsteadOfOverwriting() {
        var song = Song(loopStart: 0, loopEnd: 16)
        song.removeAll(track: 0)
        let a = song.place(track: 0, SongRegion(bar: 0, length: 4, pattern: 0))!
        let b = song.place(track: 0, SongRegion(bar: 4, length: 4, pattern: 1))!
        let c = song.place(track: 0, SongRegion(bar: 8, length: 4, pattern: 2))!
        // A nach rechts auf B (Mitte von B liegt rechts) → B und C rücken weiter
        var moved = a; moved.bar = 3
        song.placeMakingRoom(track: 0, moved)
        XCTAssertEqual(song.tracks[0].map(\.bar), [3, 7, 11])
        XCTAssertEqual(song.tracks[0].map(\.length), [4, 4, 4], "nichts gekürzt")
        // C weit nach links über B → B weicht nach links aus, A wird mitgeschoben
        var back = Song(loopStart: 0, loopEnd: 16)
        back.removeAll(track: 0)
        for r in [a, b, c] { back.place(track: 0, r) }
        var cc = c; cc.bar = 5
        back.placeMakingRoom(track: 0, cc)
        // B müsste A über den Songanfang schieben → B weicht stattdessen nach rechts aus, A bleibt
        XCTAssertEqual(back.tracks[0].first { $0.id == b.id }?.bar, 9)
        XCTAssertEqual(back.tracks[0].first { $0.id == a.id }?.bar, 0)
        // Mit Platz links: B weicht nach links aus und schiebt A mit
        var roomy = Song(loopStart: 0, loopEnd: 32)
        roomy.removeAll(track: 0)
        for r in [a, b, c] { var r = r; r.bar += 8; roomy.place(track: 0, r) }
        var c2 = c; c2.bar = 13
        roomy.placeMakingRoom(track: 0, c2)
        XCTAssertEqual(roomy.tracks[0].map(\.bar), [5, 9, 13])
        XCTAssertTrue(back.tracks[0].allSatisfy { $0.bar >= 0 })
        // Keine Überlappungen
        for track in [song.tracks[0], back.tracks[0]] {
            for (x, y) in zip(track, track.dropFirst()) { XCTAssertLessThanOrEqual(x.end, y.bar) }
        }
    }

    @MainActor
    func testSessionMoveRegionMakesRoomAndResizeStillTrims() {
        var project = Project()
        project.song = Song(loopStart: 0, loopEnd: 16)
        project.song.removeAll(track: 0)
        let session = Session(audio: nil, autosaveURL: nil, project: project)
        let a = session.addRegion(track: 0, bar: 0, length: 4)!
        _ = session.addRegion(track: 0, bar: 4, length: 4)
        session.moveRegion(track: 0, id: a, toTrack: 0, bar: 2)
        XCTAssertEqual(session.song.tracks[0].map(\.bar), [2, 6])
        session.undo()
        XCTAssertEqual(session.song.tracks[0].map(\.bar), [0, 4])
        session.resizeRegion(track: 0, id: a, length: 6)
        XCTAssertEqual(session.song.tracks[0].map(\.bar), [0, 6], "Länge ziehen kürzt weiterhin den Nachbarn")
    }

    @MainActor
    func testTrackJoinsGroupAtItsEnd() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let g = session.createGroup(tracks: [1, 2], name: "G")!
        let rows = session.trackerSlots
        // Spur 5 übers Gruppenband gezogen: Vorschau direkt hinter dem letzten Mitglied
        XCTAssertEqual(Array(session.reorderedRows(joining: 5, group: g, in: rows).prefix(4)),
                       [.lane(0), .lane(1), .lane(2), .lane(5)])
        session.joinGroup(track: 5, group: g)
        XCTAssertEqual(session.members(of: g), [1, 2, 5])
        XCTAssertEqual(Array(session.trackerSlots.prefix(5)), [.lane(0), .lane(1), .lane(2), .lane(5), .lane(3)])
        // auch in eine zugeklappte Gruppe
        session.setGroupCollapsed(g, true)
        session.joinGroup(track: 0, group: g)
        XCTAssertEqual(session.members(of: g).count, 4)
        XCTAssertEqual(session.trackerSlots.first, .group(g))
        session.undo()
        XCTAssertEqual(session.members(of: g), [1, 2, 5])
    }

    @MainActor
    func testCollapsedGroupIsOneTrackerSlot() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let g = session.createGroup(tracks: [1, 2], name: "G")!
        session.setGroupCollapsed(g, true)
        let slots = session.trackerSlots
        XCTAssertEqual(Array(slots.prefix(3)), [.lane(0), .group(g), .lane(3)])
        // Spur 0 rechts neben die zugeklappte Gruppe → bleibt außerhalb
        let moved = session.reorderedRows(dragging: .lane(0), in: slots, center: 1.2)
        XCTAssertEqual(Array(moved.prefix(2)), [.group(g), .lane(0)])
        XCTAssertNil(session.reorderGroup(track: 0, in: moved))
        // Spur 3 links neben die zugeklappte Gruppe → steht danach wirklich dort (nicht am Ende)
        let left = session.reorderedRows(dragging: .lane(3), in: slots, center: 1.4)
        XCTAssertEqual(Array(left.prefix(3)), [.lane(0), .lane(3), .group(g)])
        session.commitReorder(dragging: .lane(3), rows: left)
        XCTAssertEqual(Array(session.trackerSlots.prefix(3)), [.lane(0), .lane(3), .group(g)])
        XCTAssertNil(session.group(of: 3))
        session.undo()
        // zugeklappte Gruppe als Ganzes ans Ende des Anfangs ziehen
        let groupMoved = session.reorderedRows(dragging: .group(g), in: slots, center: 2.2)
        session.commitReorder(dragging: .group(g), rows: groupMoved)
        XCTAssertEqual(Array(session.trackerSlots.prefix(3)), [.lane(0), .lane(3), .group(g)])
    }

    @MainActor
    func testLiveReorderOfTracksAndGroups() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let g = session.createGroup(tracks: [2, 3], name: "G")!
        let rows = session.songRows.filter { $0.lane.map { effectSlot(lane: $0) == nil } ?? true }
        XCTAssertEqual(Array(rows.prefix(5)), [.lane(0), .lane(1), .group(g), .lane(2), .lane(3)])
        // Spur 0 eine Zeile nach unten gezogen → hinter Spur 1
        let down = session.reorderedRows(dragging: .lane(0), in: rows, center: 1.4)
        XCTAssertEqual(Array(down.prefix(2)), [.lane(1), .lane(0)])
        // Spur 0 zwischen Gruppenkopf und erstes Mitglied → landet in der Gruppe
        let into = session.reorderedRows(dragging: .lane(0), in: rows, center: 2.4)
        XCTAssertEqual(Array(into.prefix(4)), [.lane(1), .group(g), .lane(0), .lane(2)])
        XCTAssertEqual(session.reorderGroup(track: 0, in: into), g)
        session.commitReorder(dragging: .lane(0), rows: into)
        XCTAssertEqual(session.group(of: 0)?.id, g)
        XCTAssertEqual(Array(session.trackOrder.prefix(4)), [1, 0, 2, 3])
        session.undo()
        XCTAssertNil(session.group(of: 0))
        // Gruppe (3 Zeilen ab Zeile 2) nur gut eine halbe Zeile hoch: Oberkante über der Mitte von Spur 1 → tauscht schon
        let nudge = session.reorderedRows(dragging: .group(g), in: rows, center: 3.5 - 0.6)
        XCTAssertEqual(Array(nudge.prefix(5)), [.lane(0), .group(g), .lane(2), .lane(3), .lane(1)])
        let notYet = session.reorderedRows(dragging: .group(g), in: rows, center: 3.5 - 0.4)
        XCTAssertEqual(Array(notYet.prefix(5)), Array(rows.prefix(5)))
        // Gruppe als Block nach oben an den Anfang
        let up = session.reorderedRows(dragging: .group(g), in: rows, center: 0.5)
        XCTAssertEqual(Array(up.prefix(5)), [.group(g), .lane(2), .lane(3), .lane(0), .lane(1)])
        session.commitReorder(dragging: .group(g), rows: up)
        XCTAssertEqual(Array(session.trackOrder.prefix(4)), [2, 3, 0, 1])
        // Mitglied am Rand nach unten aus der Gruppe heraus (unter eine freie Spur)
        let rows2 = session.songRows.filter { $0.lane.map { effectSlot(lane: $0) == nil } ?? true }
        let out = session.reorderedRows(dragging: .lane(3), in: rows2, center: 4.6)
        session.commitReorder(dragging: .lane(3), rows: out)
        XCTAssertNil(session.group(of: 3))
    }

    func testCellLocksSurviveSavingAndAreLimited() throws {
        var cell = Cell(velocity: 0x80)
        cell.locks = (0..<6).map { ParamLock(param: $0, value: 0.5) } + [ParamLock(param: 5, value: 2)]
        cell = cell.sanitized()
        XCTAssertEqual(cell.locks.count, Cell.maxLocks)
        XCTAssertEqual(cell.lock(5), 1, "letzter Wert gewinnt, auf 0...1 begrenzt")
        let data = try JSONEncoder().encode(cell)
        XCTAssertEqual(try JSONDecoder().decode(Cell.self, from: data), cell)
        let old = try JSONDecoder().decode(Cell.self, from: Data(#"{"v": 128}"#.utf8))
        XCTAssertEqual(old.locks, [])
        let voice = try JSONDecoder().decode(Voice.self, from: Data(#"{"name": "K"}"#.utf8))
        XCTAssertEqual(voice.variation, 0)
    }

    @MainActor
    func testSessionStepLocksAreUndoable() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        session.checkpoint()
        session.setLock(track: 1, row: 4, param: TrackParam.tune.rawValue, 0.9)
        XCTAssertEqual(session.patterns[1].cells[4].lock(TrackParam.tune.rawValue), 0.9)
        session.clearLock(track: 1, row: 4, param: TrackParam.tune.rawValue)
        XCTAssertNil(session.patterns[1].cells[4].lock(TrackParam.tune.rawValue))
        session.undo()
        XCTAssertEqual(session.patterns[1].cells[4].lock(TrackParam.tune.rawValue), 0.9)
        session.undo()
        XCTAssertNil(session.patterns[1].cells[4].lock(TrackParam.tune.rawValue))
    }

    // MARK: Effekt-Patterns

    /// Click auf Row 0, 4, 8, 12 (16 Rows = 1 Takt) durch ein Delay (Dry 1, Wet 0); liefert je Schlag die Spitze.
    private func renderThroughDelay(_ configure: (inout EffectMachine, inout Song) -> Void,
                                    mode: PlayMode, bars: Int = 2, stopAndAudition: Bool = false) -> [Float] {
        var project = Project(bpm: 120)
        project.voices[0] = Voice(preset: VoicePreset.named("Click"))
        var pattern = TrackPattern(length: 16)
        for row in [0, 4, 8, 12] { pattern.cells[row] = Cell(velocity: 0xFF) }
        project.banks[0] = [pattern]
        var delay = EffectMachine(id: 0, kind: .delay, params: [0.45, 0, 1, 0], position: Point(0, 0))
        var song = Song(loopStart: 0, loopEnd: bars)
        configure(&delay, &song)
        project.graph = Graph(effects: [delay], connections: [Connection(.track(0), .effect(0)), Connection(.effect(0), .master)])
        project.song = song
        project.playMode = mode
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var out: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        let blocks = bars * 16 * 6_000 / 480
        for _ in 0..<blocks {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            out += l
        }
        var peaks = stride(from: 0, to: bars * 16, by: 4).map { row -> Float in
            let start = 64 + row * 6_000
            return out[start..<min(out.count, start + 2_400)].map(abs).max() ?? 0
        }
        if stopAndAudition {
            core.setPlaying(false)
            for _ in 0..<10 {
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
                }
            }
            core.trigger(track: 0, velocity: 1)
            var after: [Float] = []
            for _ in 0..<5 {
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
                }
                after += l
            }
            peaks.append(after.map(abs).max()!)
        }
        return peaks
    }

    func testEffectPatternAutomatesInLoopModeAndRestoresOnStop() {
        let peaks = renderThroughDelay({ delay, _ in
            var p = EffectPattern(length: 16)
            p[2, 0] = 1    // Dry an
            p[2, 4] = 0    // ab Row 4 stumm – Row 8 bleibt stumm (leerer Schritt hält den Wert)
            p[2, 12] = 1
            delay.patterns = [p]
        }, mode: .loop, bars: 1, stopAndAudition: true)
        XCTAssertGreaterThan(peaks[0], 0.05)
        XCTAssertLessThan(peaks[1], 0.001)
        XCTAssertLessThan(peaks[2], 0.001)
        XCTAssertGreaterThan(peaks[3], 0.05)
        XCTAssertGreaterThan(peaks[4], 0.05, "nach Stopp wieder der Grundwert")
    }

    func testEffectPatternFollowsSongRegions() {
        // Effekt-Region nur in Takt 2: Takt 1 bleibt trocken-laut, Takt 2 stumm
        let peaks = renderThroughDelay({ delay, song in
            var mute = EffectPattern(length: 16)
            mute[2, 0] = 0
            delay.patterns = [mute]
            song.place(track: effectLane(0), SongRegion(bar: 1, length: 1, pattern: 0))
        }, mode: .song, bars: 2)
        XCTAssertTrue(peaks[0..<4].allSatisfy { $0 > 0.05 }, "Takt 1 ohne Automation")
        XCTAssertTrue(peaks[4..<8].allSatisfy { $0 < 0.001 }, "Takt 2 automatisiert")
    }

    func testEffectPatternSavingAndOldProjects() throws {
        var p = EffectPattern(length: 8)
        p[1, 3] = 0.25
        p[7, 0] = 1
        let m = EffectMachine(id: 2, kind: .filter, position: Point(0, 0), patterns: [p, EffectPattern()], editPattern: 1)
        let back = try JSONDecoder().decode(EffectMachine.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
        let old = try JSONDecoder().decode(EffectMachine.self, from: Data(#"{"id": 1, "kind": 3}"#.utf8))
        XCTAssertEqual(old.patterns, [])
        let oldSong = try JSONDecoder().decode(Song.self, from: Data(#"{"regions": [[{"bar": 0, "length": 4, "pattern": 0}]]}"#.utf8))
        XCTAssertEqual(oldSong.tracks.count, songLaneCount)
        XCTAssertEqual(oldSong.tracks[effectLane(0)], [], "Effekt-Spuren starten leer")
    }

    @MainActor
    func testSessionEffectPatternsAndLanes() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project())
        guard case .effect(let slot)? = session.addEffect(.filter, at: Point(0, 0)) else { return XCTFail() }
        let lane = effectLane(slot)
        XCTAssertTrue(session.songLanes.contains(lane))
        // Zeichnen ohne Pattern legt eins an
        session.setEffectStep(slot: slot, param: 0, row: 2, 0.3)
        XCTAssertEqual(session.graph.effect(slot)?.patterns.count, 1)
        XCTAssertEqual(session.graph.effect(slot)?.currentPattern?[0, 2], 0.3)
        // Region auf der Effekt-Spur, zweites Pattern, Region darauf; erstes löschen → Nummern rücken nach
        session.addRegion(track: lane, bar: 0, length: 2)
        XCTAssertEqual(session.newEffectPattern(slot: slot), 1)
        session.addRegion(track: lane, bar: 4, length: 2, pattern: 1)
        session.selectEffectPattern(slot: slot, 0)
        session.deleteEffectPattern(slot: slot)
        XCTAssertEqual(session.song.tracks[lane].map(\.pattern), [0])
        XCTAssertEqual(session.song.tracks[lane].first?.bar, 4)
        // Effekt-Regionen wandern nicht auf Instrument-Spuren
        let id = session.song.tracks[lane][0].id
        XCTAssertNil(session.moveRegion(track: lane, id: id, toTrack: 0, bar: 0))
        // Maschine löschen leert ihre Spur; Rückgängig bringt beides zurück
        session.removeEffect(slot: slot)
        XCTAssertEqual(session.song.tracks[lane], [])
        XCTAssertFalse(session.songLanes.contains(lane))
        session.undo()
        XCTAssertEqual(session.song.tracks[lane].count, 1)
        XCTAssertEqual(session.graph.effect(slot)?.patterns.count, 1)
    }

    func testEffectLiveValuesFollowThePatternAndClearOnStop() {
        var project = Project(bpm: 120)
        var p = EffectPattern(length: 16)
        p[1, 0] = 0.25
        p[1, 8] = 0.75
        project.graph = Graph(effects: [EffectMachine(id: 0, kind: .delay, position: Point(0, 0), patterns: [p], editPattern: 0)],
                              connections: [Connection(.effect(0), .master)])
        project.playMode = .loop
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        var l = [Float](repeating: 0, count: 480), r = l
        func render(_ blocks: Int) {
            for _ in 0..<blocks {
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
                }
            }
        }
        XCTAssertEqual(core.effectLive(slot: 0).compactMap { $0 }, [], "vor dem Start ist nichts automatisiert")
        core.setPlaying(true)
        render(20)  // Row 1 (6 000 Samples je Row bei 120 BPM)
        XCTAssertEqual(core.effectLive(slot: 0)[1] ?? -1, 0.25, accuracy: 1e-6)
        XCTAssertNil(core.effectLive(slot: 0)[0], "nicht gesetzte Regler bleiben beim Grundwert")
        render(100)  // Row 9
        XCTAssertEqual(core.effectLive(slot: 0)[1] ?? -1, 0.75, accuracy: 1e-6)
        core.setPlaying(false)
        render(2)
        XCTAssertNil(core.effectLive(slot: 0)[1], "nach Stopp gilt wieder der Grundwert")
    }

    @MainActor
    func testEffectPatternsMoveBetweenMachinesOfTheSameKind() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project())
        guard case .effect(let a)? = session.addEffect(.delay, at: Point(0, 0)),
              case .effect(let b)? = session.addEffect(.delay, at: Point(0, 0)),
              case .effect(let c)? = session.addEffect(.filter, at: Point(0, 0)) else { return XCTFail() }
        session.setEffectStep(slot: a, param: 0, row: 3, 0.5)
        session.addRegion(track: effectLane(a), bar: 0, length: 2, pattern: 0)
        let id = session.song.tracks[effectLane(a)][0].id
        XCTAssertTrue(session.canShareLanes(effectLane(a), effectLane(b)))
        XCTAssertFalse(session.canShareLanes(effectLane(a), effectLane(c)), "Delay-Pattern passt nicht auf einen Filter")
        XCTAssertFalse(session.canShareLanes(effectLane(a), 0))
        XCTAssertNil(session.moveRegion(track: effectLane(a), id: id, toTrack: effectLane(c), bar: 0))
        // Verschieben auf das zweite Delay: Pattern wird dort angelegt
        XCTAssertNotNil(session.moveRegion(track: effectLane(a), id: id, toTrack: effectLane(b), bar: 2))
        XCTAssertEqual(session.song.tracks[effectLane(a)], [])
        XCTAssertEqual(session.song.tracks[effectLane(b)].first?.bar, 2)
        XCTAssertEqual(session.graph.effect(b)?.patterns.first?[0, 3], 0.5)
        // Ein gleiches Pattern wird wiederverwendet statt kopiert
        XCTAssertEqual(session.importLanePattern(from: effectLane(a), 0, into: effectLane(b)), 0)
        XCTAssertEqual(session.graph.effect(b)?.patterns.count, 1)
        // ⌫ im Effekt-Tracker leert die ganze Zeile, Rückgängig bringt sie zurück
        session.setEffectStep(slot: a, param: 2, row: 3, 0.1)
        session.clearEffectRow(slot: a, row: 3)
        XCTAssertNil(session.graph.effect(a)?.currentPattern?[0, 3])
        XCTAssertNil(session.graph.effect(a)?.currentPattern?[2, 3])
        session.undo()
        XCTAssertEqual(session.graph.effect(a)?.currentPattern?[2, 3], 0.1)
        // Öffnen springt in den Effekt-Tracker
        session.openEffectPattern(slot: b)
        XCTAssertEqual(session.workspace, .pattern)
        XCTAssertEqual(session.patternArea, .effects)
        XCTAssertEqual(session.effectCursor.slot, b)
    }

    // MARK: Wunschliste: Klangbausteine

    func testThereminPresetAndPitchMachineShiftAnOctave() {
        // Theremin: Sinus, eine Oktave höher – C-3 + 1 Oktave = 261.6 Hz
        let dry = renderBass(pitch: 12, preset: "Theremin", seconds: 0.3)
        XCTAssertEqual(fundamental(dry, from: 6_000, count: 4_800), 261.6, accuracy: 8)
        let pitch = EffectMachine(id: 0, kind: .pitch, params: MachineKind.pitch.defaults, position: Point(0, 0))
        XCTAssertEqual(MachineKind.pitch.display(0, pitch.params[0]), "+12 HT")
        let up = renderBass(pitch: 12, preset: "Theremin", seconds: 0.3, effect: pitch)
        XCTAssertEqual(fundamental(up, from: 6_000, count: 4_800), 523.3, accuracy: 20)
        XCTAssertTrue(up.allSatisfy(\.isFinite))
    }

    func testSoundDesignMachinesStayStableAndChangeTheSound() {
        let plain = Array(renderHits().joined())
        for kind in [MachineKind.voice, .pitch, .grain, .tape, .pump] {
            var params = kind.defaults
            if kind == .grain { params[7] = 1; params[1] = 1 }  // nur Wolke, dicht
            let hits = renderHits(effect: EffectMachine(id: 0, kind: kind, params: params, position: Point(0, 0)))
            let all = Array(hits.joined())
            XCTAssertTrue(all.allSatisfy(\.isFinite), "\(kind.name) bleibt endlich")
            XCTAssertLessThan(all.map(abs).max()!, 1.5, "\(kind.name) explodiert nicht")
            XCTAssertGreaterThan(all.map(abs).max()!, 0.002, "\(kind.name) lässt etwas durch")
            XCTAssertGreaterThan(zip(all, plain).map { abs($0 - $1) }.max()!, 0.001,
                                 "\(kind.name) verändert den Klang")
        }
    }

    func testVowelsSoundDifferent() {
        func render(_ vowel: Float) -> [Float] {
            Array(renderHits(effect: EffectMachine(id: 0, kind: .voice, params: [vowel, 0.5, 0.7, 0.3, 1],
                                                   position: Point(0, 0))).joined())
        }
        let a = render(0), i = render(0.5)
        XCTAssertGreaterThan(zip(a, i).map { abs($0 - $1) }.max()!, 0.01, "A und I klingen anders")
    }

    func testPumpDucksOnTheBeat() {
        let plain = renderHits()[0][0..<240].map(abs).max()!
        let pump = EffectMachine(id: 0, kind: .pump, params: [1, 0, 1, 0.5], position: Point(0, 0))  // jede 16tel, ganz
        let ducked = renderHits(effect: pump)
        XCTAssertLessThan(ducked[0][0..<240].map(abs).max()!, plain * 0.5, "Anfang des Schlags geduckt")
    }

    func testOldBassVoicesGetTheNewSoundParameters() throws {
        let voice = try JSONDecoder().decode(Voice.self, from: Data(#"{"name": "B", "generator": 2, "bass": [0, 0.3]}"#.utf8))
        XCTAssertEqual(voice.bass.count, BassParam.allCases.count)
        XCTAssertEqual(voice[BassParam.shape], 0, "alte Projekte klingen wie vorher")
        XCTAssertEqual(voice[BassParam.vibDepth], 0)
    }

    // MARK: Generatoren, Effekt-Zustand, Poly-Synth

    private func renderPoly(pitch: Int, _ configure: (inout Voice) -> Void, seconds: Double = 0.3) -> (l: [Float], r: [Float]) {
        var project = Project(bpm: 120)
        var voice = Voice(name: "P", generator: .poly)
        voice[.level] = 0.8
        voice[TrackParam.pan] = 0.5
        configure(&voice)
        project.voices[0] = voice
        var pattern = TrackPattern(length: 64)
        pattern.cells[0] = Cell(velocity: 0xC0, pitch: pitch)
        project.banks[0] = [pattern]
        project.graph = Graph(connections: [Connection(.track(0), .master)])
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var outL: [Float] = [], outR: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        for _ in 0..<Int(seconds * 100) {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            outL += l
            outR += r
        }
        return (outL, outR)
    }

    func testPolySynthPlaysChordsFromOneNote() {
        func plain(_ v: inout Voice, chord: Int) {
            v[PolyParam.saws] = 0          // ein Oszillator
            v[PolyParam.detune] = 0
            v[PolyParam.cutoff] = 1
            v[PolyParam.envAmount] = 0
            v[PolyParam.voicing] = 0       // eng
            v[PolyParam.chord] = PolyParam.chordValue(chord)
        }
        // C-3 (Tonhöhe 0 beim Poly-Synth) = 130.8 Hz
        let single = renderPoly(pitch: 0) { plain(&$0, chord: 0) }
        XCTAssertGreaterThan(single.l.map(abs).max()!, 0.05)
        XCTAssertEqual(fundamental(single.l, from: 4_800, count: 4_800), 130.8, accuracy: 3)
        // Quinte C + G: gemeinsame Periode liegt eine Oktave tiefer (65.4 Hz) – es klingen zwei Töne
        let fifth = renderPoly(pitch: 0) { plain(&$0, chord: 2) }
        XCTAssertEqual(fundamental(fifth.l, from: 4_800, count: 4_800), 65.4, accuracy: 3)
        XCTAssertEqual(PolyParam.chord.display(PolyParam.chordValue(4)), "Moll")
    }

    func testSupersawIsWideAndStable() {
        let preset = PolyPreset.all.first { $0.name == "Supersaw" }!
        let out = renderPoly(pitch: 0) { $0.poly = preset.values }
        XCTAssertTrue((out.l + out.r).allSatisfy(\.isFinite))
        XCTAssertLessThan((out.l + out.r).map(abs).max()!, 1.0)
        let diff = zip(out.l, out.r).map { abs($0 - $1) }.max()!
        XCTAssertGreaterThan(diff, 0.01, "Breite: links und rechts klingen verschieden")
    }

    @MainActor
    func testPresetNamesTheMachineUnlessItWasRenamed() throws {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        session.removeGenerator(track: 3)
        let t = try XCTUnwrap(session.addGenerator(.poly, at: Point(0, 0)))
        session.applyPolyPreset(PolyPreset.all[2], track: t)
        XCTAssertEqual(session.voices[t].name, PolyPreset.all[2].name, "automatischer Name folgt dem Preset")
        session.applyPolyPreset(PolyPreset.all[3], track: t)
        XCTAssertEqual(session.voices[t].name, PolyPreset.all[3].name)
        session.rename(track: t, "Meine Fläche")
        session.applyPolyPreset(PolyPreset.all[4], track: t)
        XCTAssertEqual(session.voices[t].name, "Meine Fläche", "eigener Name bleibt")
        session.applyPreset(VoicePreset.all[1], track: t)
        XCTAssertEqual(session.voices[t].name, "Meine Fläche")
        session.rename(track: t, "")
        session.applyBassPreset(BassPreset.all[0], track: t)
        XCTAssertEqual(session.voices[t].name, BassPreset.all[0].name, "leeres Feld = wieder automatisch")
        // Der Merker wird gespeichert; alte Projekte ohne Merker raten anhand des Namens
        let data = try JSONEncoder().encode(session.project)
        XCTAssertFalse(try JSONDecoder().decode(Project.self, from: data).voices[t].customName)
        XCTAssertTrue(Voice.isAutomaticName("Poly 2"))
        XCTAssertTrue(Voice.isAutomaticName(VoicePreset.all[0].name))
        XCTAssertFalse(Voice.isAutomaticName("Meine Fläche"))
    }

    @MainActor func testGeneratorsCanBeRemovedAndAdded() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        XCTAssertEqual(session.freeTrack, 8, "das Demo belegt 8 von \(maxTracks) Plätzen")
        session.removeGenerator(track: 3)
        XCTAssertEqual(session.freeTrack, 3)
        XCTAssertFalse(session.visibleTracks.contains(3))
        XCTAssertFalse(session.songLanes.contains(3))
        XCTAssertFalse(session.machineNodes.contains(.track(3)))
        XCTAssertTrue(session.graph.outputs(of: .track(3)).isEmpty)
        XCTAssertFalse(session.project.isAudible(3))
        XCTAssertEqual(session.addGenerator(.poly, at: Point(200, 300)), 3)
        XCTAssertEqual(session.voices[3].generator, .poly)
        XCTAssertEqual(session.voices[3].name, "Poly")
        XCTAssertEqual(session.graph.outputs(of: .track(3)).map(\.to), [.master])
        XCTAssertEqual(session.song.tracks[3].count, 1, "spielt auch im Song-Modus")
        XCTAssertEqual(session.cursorTrack, 3)
        session.undo()
        XCTAssertFalse(session.voices[3].enabled)
        session.undo()
        XCTAssertTrue(session.voices[3].enabled)
        XCTAssertEqual(session.voices[3].generator, .fm)
        // bis zum Limit auffüllen, dann ist Schluss
        for _ in 8..<maxTracks { XCTAssertNotNil(session.addGenerator(.fm, at: Point(0, 0))) }
        XCTAssertNil(session.addGenerator(.poly, at: Point(0, 0)))
        XCTAssertEqual(session.visibleTracks.count, maxTracks)
    }

    func testOldEightTrackSongsKeepTheirEffectLanes() throws {
        // Datei aus der Zeit mit 8 Spuren: Regionen 0...7 Instrumente, danach Effekt-Slots, ohne "instruments"
        var lanes: [[[String: Any]]] = Array(repeating: [], count: 8 + maxEffects)
        lanes[2] = [["bar": 1, "length": 2, "pattern": 0, "id": UUID().uuidString]]
        lanes[8 + 1] = [["bar": 4, "length": 3, "pattern": 0, "id": UUID().uuidString]]
        let json: [String: Any] = ["regions": lanes, "loopStart": 0, "loopEnd": 8]
        let song = try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(song.tracks[2].first?.bar, 1)
        XCTAssertEqual(song.tracks[effectLane(1)].first?.bar, 4, "Effekt-Spur bleibt Effekt-Spur")
        XCTAssertTrue(song.tracks[9].isEmpty)
        // Neues Format liest sich unverändert zurück
        let again = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(song))
        XCTAssertEqual(again, song)
    }

    func testEffectMuteAndBypass() throws {
        let plain = renderHits()
        let drive = EffectMachine(id: 0, kind: .drive, params: [1, 0.5, 1], position: Point(0, 0))
        let driven = renderHits(effect: drive)
        XCTAssertGreaterThan(zip(driven[1], plain[1]).map { abs($0 - $1) }.max()!, 0.01, "Drive wirkt")
        var bypassed = drive
        bypassed.bypassed = true
        let through = renderHits(effect: bypassed)
        XCTAssertLessThan(zip(through[1], plain[1]).map { abs($0 - $1) }.max()!, 1e-4, "Bypass = unbearbeitet")
        var muted = drive
        muted.muted = true
        XCTAssertLessThan(renderHits(effect: muted)[1].map(abs).max()!, 1e-5, "Stumm = still")
        let back = try JSONDecoder().decode(EffectMachine.self, from: JSONEncoder().encode(muted))
        XCTAssertTrue(back.muted)
        let old = try JSONDecoder().decode(Voice.self, from: Data(#"{"name": "K"}"#.utf8))
        XCTAssertTrue(old.enabled)
        XCTAssertEqual(old.poly, PolyParam.defaults)
    }

    // MARK: LFO

    private func renderBlocks(_ core: CoreHandle, _ blocks: Int, collect: ((CoreHandle) -> Void)? = nil) -> [Float] {
        var out: [Float] = []
        var l = [Float](repeating: 0, count: 480), r = l
        for _ in 0..<blocks {
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
            }
            out += l
            collect?(core)
        }
        return out
    }

    func testLFOSweepsAnEffectParameterAndReleasesIt() {
        var project = Project(bpm: 120)
        let lfo = LFO(id: 0, shape: .sine, sync: true, rate: LFO.syncRate(rows: 16), position: Point(0, 0),
                      targets: [LFOTarget(node: .effect(0), space: .effect, param: 0, depth: 1)])
        project.graph = Graph(effects: [EffectMachine(id: 0, kind: .filter, params: [0.5, 0.2, 0], position: Point(0, 0))],
                              connections: [Connection(.effect(0), .master)], lfos: [lfo])
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        var values: [Float] = []
        _ = renderBlocks(core, 200) { c in if let v = c.effectLive(slot: 0)[0] { values.append(v) } }  // 1 Takt = 2 s
        XCTAssertEqual(values.count, 200, "der LFO meldet den bewegten Regler")
        XCTAssertLessThan(values.min() ?? 1, 0.05, "volle Tiefe: läuft bis ganz unten")
        XCTAssertGreaterThan(values.max() ?? 0, 0.95, "… und bis ganz oben")
        XCTAssertGreaterThan(values[50], 0.9, "Sinus im Takt: nach einem Viertel oben")
        XCTAssertLessThan(values[150], 0.1, "nach drei Vierteln unten")
        XCTAssertGreaterThan(abs(core.lfoValue(slot: 0)), 0)
        XCTAssertNil(core.effectLive(slot: 0)[1], "andere Regler bleiben unberührt")

        core.setLFO(slot: 0, nil, in: project.graph)
        _ = renderBlocks(core, 2)
        XCTAssertNil(core.effectLive(slot: 0)[0], "ohne LFO gilt wieder der Grundwert")
    }

    func testLFOOnPolyCutoffMovesTheSoundAndIsReproducible() {
        func render(withLFO: Bool) -> [Float] {
            var project = Project(bpm: 120)
            var voice = Voice(name: "P", generator: .poly, poly: PolyPreset.all[0].values)
            voice[PolyParam.length] = 0
            voice[PolyParam.cutoff] = 0.4
            project.voices[0] = voice
            var pattern = TrackPattern(length: 64)
            pattern.cells[0] = Cell(velocity: 0xC0, pitch: 0)
            project.banks[0] = [pattern]
            let lfo = LFO(id: 0, shape: .random, sync: true, rate: LFO.syncRate(rows: 1), position: Point(0, 0),
                          targets: [LFOTarget(node: .track(0), space: .poly, param: PolyParam.cutoff.rawValue, depth: 0.8)])
            project.graph = Graph(connections: [Connection(.track(0), .master)], lfos: withLFO ? [lfo] : [])
            let core = CoreHandle(sampleRate: 48_000, seed: 1)
            core.load(project)
            core.setPlaying(true)
            var mods: [Float] = []
            let out = renderBlocks(core, 60) { c in
                if let v = c.trackMod(track: 0, space: .poly)[PolyParam.cutoff.rawValue] { mods.append(v) }
            }
            if withLFO {
                XCTAssertGreaterThan(Set(mods.map { ($0 * 100).rounded() }).count, 3, "Zufall springt jede Sechzehntel")
                XCTAssertNil(core.trackMod(track: 0, space: .poly)[PolyParam.reso.rawValue])
            } else {
                XCTAssertTrue(mods.isEmpty)
            }
            return out
        }
        let plain = render(withLFO: false), moved = render(withLFO: true), again = render(withLFO: true)
        XCTAssertTrue(moved.allSatisfy(\.isFinite))
        let diff = zip(plain, moved).map { abs($0 - $1) }.max() ?? 0
        XCTAssertGreaterThan(diff, 0.01, "der LFO verändert den Klang")
        XCTAssertEqual(moved, again, "gleicher Start → gleiche Zufallsfolge (auch im WAV-Export)")
    }

    func testLFORateTexts() {
        XCTAssertEqual(LFO.rateText(sync: true, rate: LFO.syncRate(rows: 16)), "1 Takt")
        XCTAssertEqual(LFO.rateText(sync: true, rate: LFO.syncRate(rows: 3)), "3/16")
        XCTAssertEqual(LFO.rateText(sync: true, rate: LFO.syncRate(rows: 8)), "1/2")
        XCTAssertEqual(LFO.rateText(sync: true, rate: LFO.syncRate(rows: 64)), "4 Takte")
        XCTAssertEqual(LFO(id: 0, sync: true, rate: LFO.syncRate(rows: 5), position: Point(0, 0)).periodRows, 5)
    }

    @MainActor
    func testLFOTargetsFollowTheMachinesAndSurviveSaving() throws {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let filterSlot = try XCTUnwrap(session.graph.effects.first { $0.kind == .filter }?.id)
        guard case .lfo(let slot)? = session.addLFO(at: Point(300, 600)) else { return XCTFail("kein LFO") }
        XCTAssertTrue(session.modulate(slot: slot, node: .effect(filterSlot)))
        XCTAssertEqual(session.graph.lfo(slot)?.targets.first?.param, 0, "Filter: Cutoff zuerst")
        XCTAssertTrue(session.modulate(slot: slot, node: .track(0)))
        XCTAssertEqual(session.graph.lfo(slot)?.targets.count, 2)
        XCTAssertTrue(session.isLFOTargetActive(session.graph.lfo(slot)!.targets[1]))
        XCTAssertFalse(session.addLFOTarget(slot: slot, session.graph.lfo(slot)!.targets[0]), "keine doppelten Ziele")
        XCTAssertFalse(session.canConnect(.lfo(slot), .master), "LFOs haben keine Audio-Kabel")

        let data = try JSONEncoder().encode(session.project)
        let loaded = try JSONDecoder().decode(Project.self, from: data)
        XCTAssertEqual(loaded.graph.lfos, session.graph.lfos)

        session.removeEffect(slot: filterSlot)
        XCTAssertEqual(session.graph.lfo(slot)?.targets.count, 1, "Ziel der gelöschten Maschine verschwindet")
        session.undo()
        XCTAssertEqual(session.graph.lfo(slot)?.targets.count, 2)
        session.select(.node(.lfo(slot)))
        session.deleteSelection()
        XCTAssertNil(session.graph.lfo(slot))
    }

    // MARK: Sprache

    /// Künstliche „Aufnahme“: drei Wörter als Sinustöne 200/400/800 Hz, je 0.25 s mit 0.05 s Pause
    private func toneClip() -> SpeechClip {
        let sr = 48_000.0, word = 12_000, gap = 2_400
        var x: [Float] = []
        var words: [SpeechWord] = []
        for (i, f) in [200.0, 400.0, 800.0].enumerated() {
            words.append(SpeechWord(start: x.count, text: "w\(i)"))
            x += (0..<word).map { Float(sin(2 * .pi * f * Double($0) / sr)) * 0.8 }
            x += [Float](repeating: 0, count: gap)
        }
        let settings = SpeechSettings(text: "w0 w1 w2")
        return SpeechClip(settings: settings, audio: Sample(name: "Töne", sampleRate: sr, left: x), spoken: settings, words: words)
    }

    private func renderSpeech(pitch: Int, seconds: Double = 0.3, _ configure: (inout Voice) -> Void) -> [Float] {
        var project = Project(bpm: 120)
        var voice = Voice(name: "S", generator: .speech)
        voice[.level] = 0.8
        voice[TrackParam.pan] = 0.5
        voice.speechClip = toneClip()
        configure(&voice)
        project.voices[0] = voice
        var pattern = TrackPattern(length: 64)
        pattern.cells[0] = Cell(velocity: 0xC0, pitch: pitch)
        project.banks[0] = [pattern]
        project.graph = Graph(connections: [Connection(.track(0), .master)])
        let core = CoreHandle(sampleRate: 48_000, seed: 1)
        core.load(project)
        core.setPlaying(true)
        return renderBlocks(core, Int(seconds * 100))
    }

    func testSpeechWordPerNotePicksTheWordAndTunes() {
        func wordMode(_ v: inout Voice) { v[SpeechParam.mode] = SpeechParam.modeValue(2) }
        let w1 = renderSpeech(pitch: 1) { wordMode(&$0) }
        XCTAssertGreaterThan(w1.map(abs).max()!, 0.05, "Wort klingt")
        XCTAssertEqual(fundamental(w1, from: 2_400, count: 4_800), 400, accuracy: 10, "C#2 = 2. Wort")
        let w2 = renderSpeech(pitch: 2) { wordMode(&$0) }
        XCTAssertEqual(fundamental(w2, from: 2_400, count: 4_800), 800, accuracy: 25, "D-2 = 3. Wort")
        // Wort per Note: über die Wortzahl hinaus wieder von vorn
        let w3 = renderSpeech(pitch: 3) { wordMode(&$0) }
        XCTAssertEqual(fundamental(w3, from: 2_400, count: 4_800), 200, accuracy: 6)
        // Tonhöhe +12 HT, Tempo bleibt: 1. Wort eine Oktave höher, Länge ~ gleich
        let up = renderSpeech(pitch: 0) { wordMode(&$0); $0[SpeechParam.tune] = (12.0 / 24 + 1) / 2 }
        XCTAssertEqual(fundamental(up, from: 2_400, count: 4_800), 400, accuracy: 15)
        let loud = up.indices.filter { abs(up[$0]) > 0.05 }
        XCTAssertEqual(Double(loud.last! - loud.first!) / 48_000, 0.25, accuracy: 0.04, "Transponieren ändert die Länge nicht")
    }

    func testSpeechSentenceModeAndStretch() {
        // Satz: eine Note spricht alles nacheinander – nach 0.65 s läuft das 3. Wort (800 Hz)
        let normal = renderSpeech(pitch: 0, seconds: 1.2) { _ in }
        XCTAssertEqual(fundamental(normal, from: 31_200, count: 4_800), 800, accuracy: 25)
        // Tempo 0.5×: doppelt so lang, an derselben Stelle erst das 2. Wort (400 Hz), Tonhöhe bleibt
        let slow = renderSpeech(pitch: 0, seconds: 1.2) { $0[SpeechParam.speed] = 0.25 }
        XCTAssertEqual(fundamental(slow, from: 31_200, count: 4_800), 400, accuracy: 12)
        let loudSlow = slow.indices.filter { abs(slow[$0]) > 0.05 }
        XCTAssertGreaterThan(Double(loudSlow.last!) / 48_000, 1.4 * 0.81, "gedehnt: hört deutlich später auf")
        XCTAssertEqual(SpeechParam.speed.display(0.25), "0.50×")
        XCTAssertEqual(SpeechParam.mode.display(SpeechParam.modeValue(2)), "Wort per Note")
    }

    func testSpeechClipCodableRoundtrip() throws {
        var voice = Voice(name: "S", generator: .speech)
        voice.speechClip = toneClip()
        voice[SpeechParam.grain] = 0.1
        let back = try JSONDecoder().decode(Voice.self, from: JSONEncoder().encode(voice))
        XCTAssertEqual(back.speechClip, voice.speechClip)
        XCTAssertEqual(back[SpeechParam.grain], 0.1)
        XCTAssertFalse(back.speechClip!.isOutdated)
        var changed = back.speechClip!
        changed.settings.text = "anders"
        XCTAssertTrue(changed.isOutdated, "neuer Text muss neu gesprochen werden")
    }

    func testSpeechMarkup() {
        let t = SpeechMarkup.tokens("Ich *bin* | {nio}")
        XCTAssertEqual(t, [.word("Ich", emphasis: false, spell: false), .word("bin", emphasis: true, spell: false),
                           .pause, .word("nio", emphasis: false, spell: true)])
        let ssml = SpeechMarkup.ssml(SpeechMarkup.tokens("{IDM} & <x>"), rate: 0.5, pitch: -20)
        XCTAssertTrue(ssml.contains("<say-as interpret-as=\"characters\">idm</say-as>"), "klein buchstabieren")
        XCTAssertTrue(ssml.contains("&amp;") && ssml.contains("&lt;x&gt;"))
        XCTAssertTrue(ssml.contains("rate=\"50%\" pitch=\"-20%\""))
    }

    func testSpeechSharedMarksAreSeparatedAtQuietSpots() {
        // zwei Wörter mit derselben Marke, dazwischen eine Pause bei 0.3 s
        var x = [Float](repeating: 0.5, count: 48_000)
        for i in 14_000..<15_000 { x[i] = 0 }
        let words = SpeechRenderer.separateShared([SpeechWord(start: 0, text: "die"), SpeechWord(start: 0, text: "Maschine")],
                                                  x, sampleRate: 48_000)
        XCTAssertEqual(words[0].start, 0)
        XCTAssertTrue((14_000..<15_000).contains(words[1].start), "Grenze in der Pause: \(words[1].start)")
    }

    @MainActor
    func testSpeechRendersGermanTextWithWordMarks() async throws {
        let voices = SpeechVoices.all
        guard voices.contains(where: { $0.language.hasPrefix("de") }) else { throw XCTSkip("keine deutsche Stimme") }
        let s = SpeechSettings(text: "Ich bin die Maschine, die {IDM} spricht.")
        let r = try await SpeechRenderer.shared.render(s)
        XCTAssertGreaterThan(r.sample.duration, 1)
        XCTAssertLessThan(r.sample.duration, 6, "Buchstabieren ohne „großes I“")
        XCTAssertEqual(r.words.map(\.text), ["Ich", "bin", "die", "Maschine", "die", "IDM", "spricht"])
        XCTAssertEqual(r.words.map(\.start), r.words.map(\.start).sorted())
        XCTAssertEqual(Set(r.words.map(\.start)).count, r.words.count, "jedes Wort hat einen eigenen Anfang")
        // Wort für Wort
        var each = s
        each.wordByWord = true
        let w = try await SpeechRenderer.shared.render(each)
        XCTAssertEqual(w.words.count, 7)
    }

    @MainActor
    func testSessionSpeechGeneratorSpeaksAndUndoes() async throws {
        guard !SpeechVoices.all.isEmpty else { throw XCTSkip("keine Stimmen") }
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        session.removeGenerator(track: 5)
        let t = try XCTUnwrap(session.addGenerator(.speech, at: Point(300, 300)))
        XCTAssertEqual(session.voices[t].generator, .speech)
        XCTAssertNotNil(session.voices[t].speechClip, "bekommt gleich einen Starttext")
        for _ in 0..<100 where session.voices[t].speechClip?.isOutdated != false {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(session.voices[t].speechClip!.isOutdated, "wurde gesprochen")
        XCTAssertFalse(session.voices[t].speechClip!.words.isEmpty)
        let before = session.voices[t].speechClip!
        var s = before.settings
        s.text = "Neu"
        session.setSpeechSettings(track: t, s, undoable: true)
        await session.speak(track: t)
        XCTAssertEqual(session.voices[t].speechClip?.words.map(\.text), ["Neu"])
        session.applySpeechPreset(SpeechPreset.all.first { $0.name == "Roboter" }!, track: t)
        XCTAssertEqual(session.voices[t].name, "Roboter", "automatischer Name folgt dem Preset")
        XCTAssertEqual(session.modParams(for: .track(t)).first?.space, .speech)
    }

    // MARK: Aufräumen

    @MainActor
    func testTidyMachinesArrangesBySignalFlowOnTheGrid() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        // Durcheinander: alles auf krumme Positionen
        for (i, n) in session.machineNodes.enumerated() {
            session.moveNode(n, to: Point(Double(37 + (i * 211) % 900), Double(53 + (i * 137) % 500)))
        }
        _ = session.addLFO(at: Point(13, 17))
        session.modulate(slot: 0, node: .master)
        let messy = session.graph
        session.tidyMachines()
        let g = session.graph
        let layout = MachineLayout()
        let nodes = session.machineNodes
        for n in nodes {
            let p = g.position(of: n)
            XCTAssertEqual(p, layout.snap(p), "\(n) liegt auf dem Raster")
        }
        // Quellen links, Ziele rechts davon
        for c in session.machineConnections {
            XCTAssertLessThan(g.position(of: c.from).x, g.position(of: c.to).x, "\(c.from) → \(c.to) läuft nach rechts")
        }
        XCTAssertEqual(g.position(of: .master).x, nodes.map { g.position(of: $0).x }.filter { _ in true }.max()!,
                       accuracy: layout.columnStep * 0.1, "Master ganz rechts (oder in der LFO-Reihe gleich weit)")
        // keine Überlappung
        for (i, a) in nodes.enumerated() {
            for b in nodes[(i + 1)...] {
                let pa = g.position(of: a), pb = g.position(of: b)
                XCTAssertFalse(abs(pa.x - pb.x) < 136 && abs(pa.y - pb.y) < 50, "\(a) und \(b) überlappen")
            }
        }
        // LFO unter allen Klang-Maschinen
        let lfoY = g.position(of: .lfo(0)).y
        XCTAssertTrue(nodes.filter { !$0.isLFO }.allSatisfy { g.position(of: $0).y < lfoY })
        // Kabel, die an einer Spalte vorbeilaufen, gehen nicht durch Kästen dieser Spalte
        for c in session.machineConnections {
            let a = g.position(of: c.from), b = g.position(of: c.to)
            for n in nodes where !n.isLFO && n != c.from && n != c.to {
                let p = g.position(of: n)
                guard p.x > a.x + 1, p.x < b.x - 1 else { continue }
                XCTAssertGreaterThanOrEqual(abs(p.y - a.y), 36, "\(n) liegt auf dem Kabel \(c.from) → \(c.to)")
            }
        }
        session.undo()
        XCTAssertEqual(session.graph, messy, "ein Schritt rückgängig")
        session.redo()
        session.tidyMachines()
        XCTAssertEqual(session.graph, g, "zweimal aufräumen ändert nichts mehr")
    }

    // MARK: Spur-Reihenfolge und Gruppen

    @MainActor
    func testTrackReorderAndGroups() throws {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        XCTAssertEqual(session.visibleTracks, Array(0..<8))
        // Spur 5 vor Spur 1
        session.moveTrack(5, before: 1, group: nil)
        XCTAssertEqual(session.visibleTracks, [0, 5, 1, 2, 3, 4, 6, 7])
        // ans Ende
        session.moveTrack(0, before: nil, group: nil)
        XCTAssertEqual(session.visibleTracks, [5, 1, 2, 3, 4, 6, 7, 0])

        // Gruppe aus 1 und 4: rückt an der Stelle von 1 zusammen
        let drums = try XCTUnwrap(session.createGroup(tracks: [1, 4], name: "Drums"))
        XCTAssertEqual(session.visibleTracks, [5, 1, 4, 2, 3, 6, 7, 0])
        XCTAssertEqual(session.members(of: drums), [1, 4])
        XCTAssertEqual(session.songRows.prefix(4), [.lane(5), .group(drums), .lane(1), .lane(4)])

        // Spur 7 in die Gruppe ziehen (vor 4)
        session.moveTrack(7, before: 4, group: drums)
        XCTAssertEqual(session.members(of: drums), [1, 7, 4])
        XCTAssertEqual(session.visibleTracks, [5, 1, 7, 4, 2, 3, 6, 0])

        // ganze Gruppe ans Ende, dann vor Spur 5
        session.moveGroup(drums, before: nil)
        XCTAssertEqual(session.visibleTracks, [5, 2, 3, 6, 0, 1, 7, 4])
        session.moveGroup(drums, before: 5)
        XCTAssertEqual(session.visibleTracks, [1, 7, 4, 5, 2, 3, 6, 0])

        // Zuklappen: Tracker zeigt die Mitglieder nicht, Song nur den Gruppenkopf
        session.setCursor(track: 7)
        session.setGroupCollapsed(drums, true)
        XCTAssertEqual(session.trackerColumns, [5, 2, 3, 6, 0])
        XCTAssertEqual(session.songRows.first, .group(drums))
        XCTAssertEqual(session.songRows[1], .lane(5))
        XCTAssertEqual(session.cursorTrack, 5, "Cursor verlässt die zugeklappte Gruppe")
        session.setGroupCollapsed(drums, false)

        // Gruppe stumm
        session.setGroupMuted(drums, true)
        XCTAssertTrue(session.isGroupMuted(drums))
        XCTAssertTrue([1, 7, 4].allSatisfy { session.voices[$0].muted })
        XCTAssertFalse(session.voices[5].muted)
        session.setGroupMuted(drums, false)

        // Spur verlässt die Gruppe: steht danach direkt dahinter
        session.removeFromGroup(track: 7)
        XCTAssertEqual(session.members(of: drums), [1, 4])
        XCTAssertEqual(session.visibleTracks, [1, 4, 7, 5, 2, 3, 6, 0])

        // speichern und laden
        let back = try Project.decode(session.project.jsonData())
        XCTAssertEqual(back.trackOrder, session.trackOrder)
        XCTAssertEqual(back.trackGroups.map(\.name), ["Drums"])

        // Rückgängig: Schritt für Schritt zurück
        session.undo()
        XCTAssertEqual(session.members(of: drums), [1, 7, 4])
        session.ungroup(drums)
        XCTAssertTrue(session.trackGroups.isEmpty)
        XCTAssertEqual(session.visibleTracks, [1, 7, 4, 5, 2, 3, 6, 0], "Auflösen lässt die Spuren stehen")

        // Gruppe verschwindet, wenn ihre letzte Spur sie verlässt
        let solo = try XCTUnwrap(session.createGroup(tracks: [3]))
        session.moveTrack(3, before: nil, group: nil)
        XCTAssertNil(session.group(id: solo))
    }

    func testOldProjectsGetDefaultOrderAndInvalidGroupsAreCleaned() throws {
        var json = try JSONSerialization.jsonObject(with: Project.demo().jsonData()) as! [String: Any]
        json.removeValue(forKey: "order")
        json["groups"] = [["id": UUID().uuidString, "name": "Leer", "color": 2, "collapsed": false, "tracks": [99]]]
        let p = try Project.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(p.trackOrder, Array(0..<maxTracks))
        XCTAssertTrue(p.trackGroups.isEmpty, "Gruppe ohne gültige Spur fällt weg")
        XCTAssertEqual(TrackOrdering.normalized([3, 3, 1, 42]), [3, 1, 0, 2] + Array(4..<maxTracks))
    }

    @MainActor
    func testNewGeneratorGoesToTheEndWithoutGroup() throws {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let g = try XCTUnwrap(session.createGroup(tracks: [2, 6]))
        session.removeGenerator(track: 2)
        XCTAssertEqual(session.members(of: g), [6], "gelöschte Spur ist unsichtbar")
        let t = try XCTUnwrap(session.addGenerator(.bass, at: Point(100, 100)))
        XCTAssertEqual(t, 2)
        XCTAssertNil(session.group(of: 2))
        XCTAssertEqual(session.visibleTracks.last, 2)
    }

    // MARK: Aufräumen, Gruppen verlängern, Raster

    func testPresetCategoriesHoldEveryPresetOnce() {
        func check<P: NamedPreset>(_ cats: [PresetCategory<P>], _ all: [P], file: StaticString = #filePath, line: UInt = #line) {
            let names = cats.flatMap { $0.presets.map(\.name) }
            XCTAssertEqual(names.count, Set(names).count, "kein Preset doppelt", file: file, line: line)
            XCTAssertEqual(Set(names), Set(all.map(\.name)), "jedes Preset einsortiert", file: file, line: line)
            XCTAssertFalse(cats.contains { $0.name == "Weitere" }, "nichts übrig geblieben", file: file, line: line)
        }
        check(VoicePreset.categories, VoicePreset.everything)
        check(BassPreset.categories, BassPreset.all)
        check(PolyPreset.categories, PolyPreset.all)
        check(BrassPreset.categories, BrassPreset.all)
        check(SpeechPreset.categories, SpeechPreset.all)
        XCTAssertTrue(Voice.isAutomaticName("Berlin Kick"))
    }

    func testKitPresetsForEverySynth() {
        let kitNames = DrumKit.all.map { $0.name }
        func check<P: NamedPreset>(_ kits: [PresetCategory<P>], _ everything: [P], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(kits.map(\.name), kitNames, "gleiche Kits wie im Kit-Menü", file: file, line: line)
            for kit in kits { XCTAssertTrue((2...3).contains(kit.presets.count), kit.name, file: file, line: line) }
            let names = everything.map(\.name)
            XCTAssertEqual(names.count, Set(names).count, "Namen eindeutig", file: file, line: line)
        }
        check(BassPreset.kits, BassPreset.everything)
        check(PolyPreset.kits, PolyPreset.everything)
        check(BrassPreset.kits, BrassPreset.everything)
        XCTAssertTrue(Voice.isAutomaticName("Tokyo Shibuya-Keys"))
        XCTAssertEqual(Generator.allCases.first, .fm)
        XCTAssertEqual(Generator.allCases.suffix(2), [.speech, .slicer])
        XCTAssertEqual(Set(Generator.allCases).count, 14, "alle Generatoren im Menü")
    }

    @MainActor
    func testGroupRegionsGrowTogether() throws {
        var project = Project()
        for t in 2..<maxTracks { project.voices[t].enabled = false }
        let session = Session(audio: nil, autosaveURL: nil, project: project)
        let made = session.addKit(.berlin, at: Point(100, 100))
        let end = try XCTUnwrap(session.song.tracks[made[0]].first).end
        let targets = session.extendTargets(lanes: made, end: end)
        XCTAssertEqual(targets.count, made.count)
        session.resizeRegions(targets, by: 4)
        for t in made { XCTAssertEqual(session.song.tracks[t].first?.end, end + 4) }
        session.undo()
        for t in made { XCTAssertEqual(session.song.tracks[t].first?.end, end, "ein Rückgängig-Schritt") }
    }

    @MainActor
    func testGroupSnapKeepsSpacingAndMuteSoloAll() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        session.moveNode(.track(0), to: Point(130, 101))
        session.moveNode(.track(1), to: Point(130, 173))
        session.snapNodes([.track(0), .track(1)], anchor: .track(0))
        let a = session.graph.position(of: .track(0)), b = session.graph.position(of: .track(1))
        XCTAssertEqual(a, MachineLayout().snap(a), "Anker liegt auf dem Raster")
        XCTAssertEqual(b.y - a.y, 72, "Abstand bleibt")
        XCTAssertEqual(b.x, a.x)

        session.setAllMuted(true)
        XCTAssertTrue(session.anyMuted)
        XCTAssertFalse((0..<maxTracks).contains { session.isAudible($0) })
        session.setAllMuted(false)
        session.setSolo(track: 2, true)
        XCTAssertTrue(session.anySolo)
        session.setAllSolo(false)
        XCTAssertFalse(session.anySolo)
        session.setLength(track: 0, 24, undoable: false)
        XCTAssertEqual(session.patterns[0].length, 24)
    }

    // MARK: Wavetable, Physik, Granular, Sampler, Drone, Chip

    func testEveryNewSynthPresetSoundsAndStaysClean() {
        let newGenerators: [Generator] = [.wave, .phys, .grain, .sampler, .drone, .chip, .strings, .robo]
        for g in newGenerators {
            XCTAssertEqual(g.synthParams.count, Int(mk_gen_param_count(Int32(g.rawValue))), "\(g.name): Regler wie im Kern")
            XCTAssertFalse(SynthPreset.categories(g).isEmpty, g.name)
            let presets = SynthPreset.categories(g).flatMap(\.presets) + SynthPreset.kits(g).flatMap(\.presets)
            for preset in presets {
                var voice = Voice(name: preset.name, generator: g)
                voice.setSynthValues(g, preset.values)
                let out = renderVoice(voice, seconds: 0.4)
                let peak = out.map(abs).max() ?? 0
                XCTAssertGreaterThan(peak, 0.003, "\(preset.name) klingt")
                XCTAssertLessThan(peak, 1.5, "\(preset.name) übersteuert nicht")
                XCTAssertFalse(out.contains { !$0.isFinite }, "\(preset.name) ohne NaN")
            }
        }
        let names = SynthPreset.everything.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "Preset-Namen eindeutig")
        for g in newGenerators where g != .robo {  // Sprachcomputer: erstmal nur die vier natürlichen Stimmen
            XCTAssertEqual(SynthPreset.kits(g).map(\.name), DrumKit.all.map(\.name), "\(g.name): ein Fach je Kit")
        }
    }

    /// Stopp macht jeden Generator sofort still – auch gehaltene Noten und lange Release-Zeiten
    func testStopSilencesEveryGenerator() {
        for g in Generator.allCases {
            var project = Project(bpm: 120)
            var v = Voice(name: g.name, generator: g)
            if g.synthKey != nil {  // längster gehaltener Klang der Art
                let held = SynthPreset.categories(g).flatMap(\.presets).last ?? SynthPreset("x", g, [:])
                v.setSynthValues(g, held.values)
                if let length = g.synthParam("length") { v[length] = 1 }
                if let release = g.synthParam("release") { v[release] = 1 }
            }
            project.voices[0] = v
            var pattern = TrackPattern(length: 64)
            pattern.cells[0] = Cell(velocity: 0xC0, pitch: 0)
            project.banks[0] = [pattern]
            project.graph = Graph(connections: [Connection(.track(0), .master)])
            let core = CoreHandle(sampleRate: 48_000, seed: 1)
            core.load(project)
            core.setPlaying(true)
            var l = [Float](repeating: 0, count: 480), r = l
            func block() -> Float {
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in core.render(left: lp.baseAddress!, right: rp.baseAddress!, frames: 480) }
                }
                return max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
            }
            for _ in 0..<50 { _ = block() }
            core.setPlaying(false)
            for _ in 0..<5 { _ = block() }  // ausblenden
            var tail: Float = 0
            for _ in 0..<20 { tail = max(tail, block()) }
            XCTAssertLessThan(tail, 0.0001, "\(g.name) klingt nach dem Stopp weiter")
        }
    }

    func testPhonemizerGermanRules() {
        func say(_ text: String) -> String { Phonemizer.display(Phonemizer.phonemes(text)) }
        XCTAssertEqual(say("Schach"), "schAx.")
        XCTAssertEqual(say("Tag"), "tAːk.")
        XCTAssertEqual(say("ich"), "Ich.")
        XCTAssertTrue(say("Sprachcomputer").hasPrefix("schprAx"), say("Sprachcomputer"))
        XCTAssertTrue(say("Mutter").hasSuffix("a."), "-er wird zu a: \(say("Mutter"))")
        XCTAssertEqual(say("303"), say("dreihundertdrei"))
        XCTAssertTrue(say("Haus").contains("au") || say("Haus").contains("Au"), say("Haus"))
        XCTAssertTrue(say("Wie geht es?").hasSuffix("?"))
        // Regler-Reihenfolge wie im C-Kern
        XCTAssertEqual(Generator.robo.synthParam("breath")!.index, Int(MK_RB_BREATH.rawValue))
        XCTAssertEqual(Generator.robo.synthParam("ring")!.index, Int(MK_RB_RING.rawValue))
        XCTAssertEqual(Generator.robo.synthParam("glide")!.index, Int(MK_RB_GLIDE.rawValue))
        XCTAssertEqual(Generator.strings.synthParam("glide")!.index, Int(MK_ST_GLIDE.rawValue))
        XCTAssertEqual(Generator.strings.synthParam("cutoff")!.index, Int(MK_ST_CUTOFF.rawValue))
        // für alle neuen Generatoren: Oktave und Notenlänge liegen dort, wo der Kern sie erwartet
        for g in Generator.allCases where g.synthKey != nil {
            if let o = g.synthParam("octave") { XCTAssertEqual(o.mapped(0), -2, "\(g.name): Oktave am richtigen Platz") }
            if let l = g.synthParam("length") {
                XCTAssertEqual(l.mapped(1), 0, "\(g.name): Notenlänge am richtigen Platz")
                XCTAssertGreaterThan(l.mapped(0.5), 0)
            }
        }
        // Silben: „Computer“ hat drei, „Sprachcomputer“ vier
        let list = Phonemizer.phonemes("Computer")
        XCTAssertEqual(list.filter { $0.code.isVowel && !$0.flags.contains(.glide) }.count, 3)
    }

    func testRoboSpeaksSingsAndChangesVowels() {
        func voice(_ text: String, _ settings: KeyValuePairs<String, Float>) -> Voice {
            var v = Voice(name: "R", generator: .robo)
            v.setSynthValues(.robo, SynthPreset("Test", .robo, settings).values)
            v.robo = text
            return v
        }
        func rms(_ x: ArraySlice<Float>) -> Float { (x.map { $0 * $0 }.reduce(0, +) / Float(max(1, x.count))).squareRoot() }
        let sr = 48_000
        // spricht und hört am Ende des Satzes auf
        let short = renderVoice(voice("Ja", ["mode": 0]), seconds: 1.2)
        XCTAssertGreaterThan(rms(short[0..<(sr / 4)]), 0.01, "spricht")
        XCTAssertLessThan(rms(short[sr...]), 0.0005, "verstummt nach dem Wort")
        // Silbe: der Vokal hält, solange die Note hält
        let sung = renderVoice(voice("Ja", ["mode": 2, "length": .infinity]), seconds: 1.2)
        XCTAssertGreaterThan(rms(sung[sr...]), 0.01, "singt den Vokal weiter")
        // Vokale klingen verschieden: i ist heller als u
        func brightness(_ x: [Float]) -> Float {
            rms(zip(x, x.dropFirst()).map { $1 - $0 }[...]) / max(1e-6, rms(x[...]))
        }
        let i = renderVoice(voice("Ii", ["mode": 2, "source": 0, "length": .infinity]), seconds: 0.6)
        let u = renderVoice(voice("Uu", ["mode": 2, "source": 0, "length": .infinity]), seconds: 0.6)
        XCTAssertGreaterThan(brightness(Array(i[(sr / 5)...])), brightness(Array(u[(sr / 5)...])) * 1.3)
        // menschliche Stimme: offenes a heller als u
        let ha = renderVoice(voice("Aa", ["mode": 2, "source": 2, "length": .infinity]), seconds: 0.6)
        let hu = renderVoice(voice("Uu", ["mode": 2, "source": 2, "length": .infinity]), seconds: 0.6)
        XCTAssertGreaterThan(brightness(Array(ha[(sr / 5)...])), brightness(Array(hu[(sr / 5)...])) * 1.3)
        // Sprachmelodie: Aussage fällt am Ende, Frage steigt
        func pitch(_ x: ArraySlice<Float>) -> Float {
            let part = Array(x)
            var bestLag = 0
            var best: Float = -.infinity
            for lag in (sr / 400)...(sr / 70) {
                var c: Float = 0
                for i in 0..<(part.count - lag) { c += part[i] * part[i + lag] }
                c /= Float(part.count - lag)
                if c > best * 1.02 { best = c; bestLag = lag }  // kleinste passende Periode
            }
            return Float(sr) / Float(bestLag)
        }
        func endMove(_ text: String) -> Float {
            let x = renderVoice(voice(text, ["mode": 0, "source": 2, "intonation": 0.5]), seconds: 2)
            let win = sr / 100
            var end = 0
            let peak = x.map { abs($0) }.max()!
            for i in stride(from: 0, to: x.count - win, by: win) where rms(x[i..<(i + win)]) > peak * 0.1 { end = i }
            let late = pitch(x[(end - sr * 6 / 100)..<(end - sr / 50)])
            let early = pitch(x[(end - sr * 22 / 100)..<(end - sr * 18 / 100)])
            return 12 * log2(late / early)
        }
        XCTAssertLessThan(endMove("Das ist da."), -1, "Aussage fällt am Ende")
        XCTAssertGreaterThan(endMove("Das ist da?"), 1.5, "Frage steigt am Ende")
        // Wort für Wort: jede Note spricht nur ein Wort
        let words = renderVoice(voice("eins zwei drei vier fünf sechs", ["mode": 1]), seconds: 1.5)
        XCTAssertLessThan(rms(words[(sr * 6 / 5)...]), 0.0005, "nur ein Wort je Note")
    }

    func testStringsArticulationsBehave() {
        func voice(_ settings: KeyValuePairs<String, Float>) -> Voice {
            var v = Voice(name: "S", generator: .strings)
            v.setSynthValues(.strings, SynthPreset("Test", .strings, settings).values)
            return v
        }
        func rms(_ x: ArraySlice<Float>) -> Float { (x.map { $0 * $0 }.reduce(0, +) / Float(max(1, x.count))).squareRoot() }
        let sr = 48_000
        // gestrichen hält, Spiccato ist kurz, Pizzicato klingt aus
        let bowed = renderVoice(voice(["artic": 0, "attack": 0.02, "length": .infinity]), seconds: 1)
        let spicc = renderVoice(voice(["artic": 2, "length": .infinity]), seconds: 1)
        let pizz = renderVoice(voice(["artic": 3, "length": .infinity]), seconds: 1)
        XCTAssertGreaterThan(rms(bowed[(sr * 8 / 10)...]), rms(bowed[(sr / 10)..<(sr / 5)]) * 0.6, "gestrichen hält")
        XCTAssertLessThan(rms(spicc[(sr / 2)...]), rms(spicc[0..<(sr / 10)]) * 0.05, "Spiccato ist kurz")
        XCTAssertLessThan(rms(pizz[(sr * 8 / 10)...]), rms(pizz[0..<(sr / 10)]) * 0.5, "Pizzicato klingt aus")
        XCTAssertGreaterThan(rms(pizz[0..<(sr / 10)]), 0.01, "Pizzicato klingt")
        // Pizzicato stimmt: Nulldurchgänge passen zum Grundton (C-3 ≈ 130.8 Hz)
        let solo = renderVoice(voice(["artic": 3, "section": 0, "pressure": 0.1, "length": .infinity]), seconds: 0.6)
        let part = Array(solo[(sr / 20)..<(sr / 4)])
        var bestLag = 0
        var best: Float = -.infinity
        for lag in (sr / 400)...(sr / 60) {
            var c: Float = 0
            for i in 0..<(part.count - lag) { c += part[i] * part[i + lag] }
            if c > best { best = c; bestLag = lag }
        }
        XCTAssertEqual(Double(sr) / Double(bestLag), 130.8, accuracy: 6, "Pizzicato-Saite stimmt")
        // Kontaktstelle: am Steg heller als am Griffbrett
        func brightness(_ x: [Float]) -> Float {
            rms(zip(x, x.dropFirst()).map { $1 - $0 }[...]) / max(1e-6, rms(x[...]))
        }
        let tasto = renderVoice(voice(["position": 0, "length": .infinity]), seconds: 0.6)
        let ponti = renderVoice(voice(["position": 1, "length": .infinity]), seconds: 0.6)
        XCTAssertGreaterThan(brightness(ponti), brightness(tasto) * 1.5)
    }

    func testSynthPresetValuesRoundTrip() {
        let p = Generator.wave.synthParam("cutoff")!
        XCTAssertEqual(p.mapped(p.normalized(900)), 900, accuracy: 1)
        let octave = Generator.chip.synthParam("octave")!
        XCTAssertEqual(octave.mapped(octave.normalized(-1)), -1)
        let length = Generator.drone.synthParam("length")!
        XCTAssertEqual(length.normalized(.infinity), 1)
        XCTAssertEqual(length.mapped(length.normalized(2)), 2, accuracy: 0.01)
        let unison = Generator.wave.synthParam("unison")!
        XCTAssertEqual(unison.mapped(unison.normalized(5)), 5)

        // gespeichert und wieder geladen
        var project = Project(bpm: 120)
        let preset = SynthPreset.categories(.grain)[0].presets[0]
        project.voices[2] = Voice(name: "G", generator: .grain)
        project.voices[2].setSynthValues(.grain, preset.values)
        let back = try! JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(back.voices[2].generator, .grain)
        XCTAssertEqual(back.voices[2].synthValues(.grain), preset.values)
    }

    @MainActor
    func testDeleteSeveralMachinesInOneStep() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let effect = session.graph.effects.first!.id
        session.markedNodes = [.track(1), .track(2), .effect(effect), .master]
        session.deleteSelection()
        XCTAssertFalse(session.voices[1].enabled)
        XCTAssertFalse(session.voices[2].enabled)
        XCTAssertNil(session.graph.effectIndex(effect))
        XCTAssertTrue(session.markedNodes.isEmpty)
        session.undo()
        XCTAssertTrue(session.voices[1].enabled && session.voices[2].enabled, "ein Rückgängig bringt alle zurück")
        XCTAssertNotNil(session.graph.effectIndex(effect))

        session.markedLanes = [3, 4]
        session.deleteMarkedLanes()
        XCTAssertFalse(session.voices[3].enabled || session.voices[4].enabled)
        XCTAssertTrue(session.voices[5].enabled)
    }

    @MainActor
    func testReplaceAndDeleteKitGroup() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let made = session.addKit(.berlin, at: Point(400, 300))
        let gid = session.group(of: made[0])!.id
        session.setGroupColor(gid, 5)
        let index = session.trackOrder.firstIndex(of: made[0])!
        let fresh = session.replaceGroup(gid, with: .tokyo)
        XCTAssertEqual(fresh.count, DrumKit.tokyo.parts.count)
        let g = session.group(of: fresh[0])!
        XCTAssertEqual(g.name, DrumKit.tokyo.name)
        XCTAssertEqual(g.color, 5, "Farbe bleibt")
        XCTAssertEqual(session.trackOrder.firstIndex(of: fresh[0]), index, "gleiche Stelle in der Reihenfolge")
        XCTAssertEqual(session.trackGroups.filter { $0.name == DrumKit.berlin.name }.count, 0)
        session.undo()
        XCTAssertEqual(session.group(of: made[0])?.name, DrumKit.berlin.name, "ein Rückgängig stellt das alte Kit her")

        session.deleteGroup(gid)
        XCTAssertTrue(made.allSatisfy { !session.voices[$0].enabled })
        XCTAssertNil(session.group(id: gid))
        session.undo()
        XCTAssertTrue(made.allSatisfy { session.voices[$0].enabled })
    }

    @MainActor
    func testPatternBlockCopyPasteMoveTranspose() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let cols = session.trackerColumns
        let (a, b) = (cols[0], cols[1])
        for t in [a, b] {
            var p = TrackPattern(length: 16)
            p.cells[0].velocity = 0x80
            p.cells[1].velocity = 0x40
            p.cells[1].pitch = 3
            session.setPattern(track: t, p)
        }
        session.selectBlock(from: TrackerSpot(track: a, row: 0), to: TrackerSpot(track: b, row: 1))
        XCTAssertEqual(session.block, PatternBlock(tracks: [a, b], rows: 0...1))
        session.copyBlock()
        session.clearBlockSelection()
        session.setCursor(track: a, row: 8)
        session.pasteBlock()
        XCTAssertEqual(session.patterns[b].cells[9].pitch, 3)
        XCTAssertEqual(session.patterns[a].cells[8].velocity, 0x80)
        XCTAssertEqual(session.block, PatternBlock(tracks: [a, b], rows: 8...9), "eingefügter Bereich ist markiert")

        session.moveBlock(rows: 2, columns: 0)
        XCTAssertFalse(session.patterns[a].cells[8].hasTrigger)
        XCTAssertEqual(session.patterns[a].cells[10].velocity, 0x80)
        XCTAssertEqual(session.block?.rows, 10...11)

        session.transposeBlock(12)
        XCTAssertEqual(session.patterns[b].cells[11].pitch, 15)
        XCTAssertEqual(session.patterns[b].cells[1].pitch, 3, "außerhalb unverändert")

        session.duplicateBlock()
        XCTAssertEqual(session.patterns[b].cells[13].pitch, 15)
        session.undo()
        XCTAssertFalse(session.patterns[b].cells[13].hasTrigger, "jede Aktion ein Rückgängig-Schritt")

        XCTAssertNil(session.block, "Rückgängig hebt die Markierung auf")
        session.selectBlock(from: TrackerSpot(track: a, row: 10), to: TrackerSpot(track: b, row: 11))
        session.cutBlock()
        XCTAssertFalse(session.patterns[a].cells[10].hasTrigger)
        XCTAssertEqual(session.patternClip?.columns.count, 2)
    }

    @MainActor
    func testResizeCollapsedGroupRepeatsContent() {
        let session = Session(audio: nil, autosaveURL: nil, project: Project.demo())
        let made = session.addKit(.berlin, at: Point(100, 100))
        let gid = session.group(of: made[0])!.id
        var p = TrackPattern(length: 16)
        p.cells[2].velocity = 0x90
        session.setPattern(track: made[0], p)
        let base = Dictionary(uniqueKeysWithValues: made.map { ($0, session.patterns[$0]) })
        session.resizeGroup(gid, length: 48, base: base)
        XCTAssertTrue(made.allSatisfy { session.patterns[$0].length == 48 })
        XCTAssertEqual(session.patterns[made[0]].cells[18].velocity, 0x90)
        XCTAssertEqual(session.patterns[made[0]].cells[34].velocity, 0x90)
        session.resizeGroup(gid, length: 16, base: base)
        session.resizeGroup(gid, length: 32, base: base)
        XCTAssertEqual(session.patterns[made[0]].cells[18].velocity, 0x90)
    }

    @MainActor
    func testCityKitsUseExistingPresets() {
        for kit in DrumKit.all {
            XCTAssertLessThanOrEqual(kit.parts.count, 8, kit.name)
            for part in kit.parts {
                let known = part.generator == .poly ? PolyPreset.everything.map(\.name) : VoicePreset.everything.map(\.name)
                XCTAssertTrue(known.contains(part.preset), "\(kit.name): \(part.preset)")
                XCTAssertGreaterThan(part.pattern.cells.prefix(16).filter(\.hasTrigger).count, 0)
            }
        }
        let names = VoicePreset.everything.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "Preset-Namen eindeutig")
        XCTAssertEqual(DrumKit.glasgow.parts[3].pattern.cells[13].ratchet, 4, "Trap-Wirbel")
        var project = Project()
        for t in 0..<maxTracks { project.voices[t].enabled = false }
        let session = Session(audio: nil, autosaveURL: nil, project: project)
        let made = session.addKit(.detroit, at: Point(100, 100))
        XCTAssertEqual(session.voices[made.last!].generator, .poly, "Detroit-Stab ist ein Poly-Synth")
        XCTAssertEqual(session.patterns[made.last!].cells[10].pitch, 3)
        for name in ["Jungle Kick", "Latex-Snare", "Spielzeug-Glocke"] {
            let out = renderVoice(Voice(preset: VoicePreset.named(name)), seconds: 0.3)
            XCTAssertGreaterThan(out.map(abs).max()!, 0.01, name)
            XCTAssertLessThan(out.map(abs).max()!, 1.5, name)
        }
    }
}
