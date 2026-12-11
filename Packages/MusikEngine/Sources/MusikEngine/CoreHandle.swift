import DSPCore
import Foundation

/// Dünne Swift-Hülle um eine Instanz des C++-Kerns.
/// Setter sind vom Main-Thread aufrufbar, `render` nur von genau einem Audio-Thread.
public final class CoreHandle: @unchecked Sendable {
    public let pointer: OpaquePointer
    public let sampleRate: Double
    /// Welches Sample der Kern pro Spur hat – vermeidet erneutes Kopieren (z. B. bei Undo).
    private var loadedSamples = [UUID?](repeating: nil, count: maxTracks)
    /// Wie viele Patterns je Spur zuletzt übertragen wurden (alte darüber werden geleert).
    private var sentPatternCount = [Int](repeating: 0, count: maxTracks)
    /// Welche Sprach-Aufnahme der Kern pro Spur hat
    private var loadedSpeech = [UUID?](repeating: nil, count: maxTracks)
    private var loadedRobo = [String?](repeating: nil, count: maxTracks)

    public init(sampleRate: Double, seed: UInt32 = .random(in: 1...UInt32.max)) {
        guard let p = mk_engine_create(sampleRate, seed) else {
            fatalError("DSP-Kern konnte nicht erzeugt werden")
        }
        pointer = p
        self.sampleRate = sampleRate
    }

    deinit { mk_engine_destroy(pointer) }

    public func setPlaying(_ on: Bool) { mk_set_playing(pointer, on ? 1 : 0) }
    public func setBPM(_ bpm: Float) { mk_set_bpm(pointer, bpm) }
    public func setSwing(_ swing: Float) { mk_set_swing(pointer, swing) }

    public func setCell(track: Int, pattern: Int, row: Int, cell: Cell) {
        mk_set_cell(pointer, Int32(track), Int32(pattern), Int32(row), cell.coreCell)
    }

    public func setLength(track: Int, pattern: Int, length: Int) {
        mk_set_track_length(pointer, Int32(track), Int32(pattern), Int32(length))
    }
    public func setActive(track: Int, active: Bool) { mk_set_track_active(pointer, Int32(track), active ? 1 : 0) }

    public func setParam(track: Int, _ param: TrackParam, _ value: Float) {
        mk_set_track_param(pointer, Int32(track), Int32(param.rawValue), value)
    }

    // MARK: Signalgraph

    public func setMasterVolume(_ value: Float) { mk_set_master_volume(pointer, value) }

    public func setEffect(slot: Int, kind: MachineKind?) {
        mk_set_effect(pointer, Int32(slot), Int32(kind?.rawValue ?? 0))
    }

    public func setEffectParam(slot: Int, _ param: Int, _ value: Float) {
        mk_set_effect_param(pointer, Int32(slot), Int32(param), value)
    }

    @discardableResult
    public func setRouting(_ graph: Graph) -> Bool {
        let conns = graph.coreConnections
        return conns.withUnsafeBufferPointer { mk_set_routing(pointer, $0.baseAddress, Int32($0.count)) } != 0
    }

    public func setConnectionGain(index: Int, _ gain: Float) { mk_set_connection_gain(pointer, Int32(index), gain) }
    public func collectGarbage() { mk_collect_garbage(pointer) }

    public func setEffectMachine(_ machine: EffectMachine) {
        setEffect(slot: machine.id, kind: machine.kind)
        for (p, v) in machine.params.enumerated() { setEffectParam(slot: machine.id, p, v) }
        setEffectPatterns(machine)
        setEffectState(slot: machine.id, muted: machine.muted, bypassed: machine.bypassed)
    }

    public func setEffectState(slot: Int, muted: Bool, bypassed: Bool) {
        mk_set_effect_state(pointer, Int32(slot), muted ? 1 : 0, bypassed ? 1 : 0)
    }

    // MARK: Effekt-Patterns

    public func setEffectPattern(slot: Int, index: Int, _ pattern: EffectPattern?) {
        if let pattern {
            pattern.coreValues.withUnsafeBufferPointer {
                mk_set_effect_pattern(pointer, Int32(slot), Int32(index), $0.baseAddress, Int32(pattern.length))
            }
        } else {
            mk_set_effect_pattern(pointer, Int32(slot), Int32(index), nil, 16)
        }
    }

    /// Alle Patterns der Maschine plus das Loop-Pattern (überzählige Plätze werden geleert)
    public func setEffectPatterns(_ machine: EffectMachine) {
        for i in 0..<maxEffectPatterns {
            setEffectPattern(slot: machine.id, index: i, i < machine.patterns.count ? machine.patterns[i] : nil)
        }
        setEffectEditPattern(slot: machine.id, machine.patterns.isEmpty ? -1 : machine.editPattern)
    }

    public func setEffectEditPattern(slot: Int, _ index: Int) {
        mk_set_effect_edit_pattern(pointer, Int32(slot), Int32(index))
    }

    public func setEffectSong(slot: Int, _ song: Song) {
        let (patterns, starts) = song.resolved(track: effectLane(slot))
        patterns.withUnsafeBufferPointer { p in
            starts.withUnsafeBufferPointer { s in mk_set_effect_song(pointer, Int32(slot), p.baseAddress, s.baseAddress) }
        }
    }

    public func effectPosition(slot: Int) -> Int { Int(mk_get_effect_position(pointer, Int32(slot))) }
    public func effectPlayingPattern(slot: Int) -> Int { Int(mk_get_effect_playing_pattern(pointer, Int32(slot))) }

    /// Gerade vom Effekt-Pattern gesetzte Werte: nur die automatisierten Regler (sonst nil)
    public func effectLive(slot: Int) -> [Float?] {
        var v = [Float](repeating: 0, count: Int(MK_MAX_MACHINE_PARAMS))
        let mask = v.withUnsafeMutableBufferPointer { mk_get_effect_live(pointer, Int32(slot), $0.baseAddress) }
        return v.indices.map { mask & (1 << UInt32($0)) != 0 ? v[$0] : nil }
    }

    /// Überträgt den kompletten Graphen (alle Slots, Verbindungen, Master).
    public func loadGraph(_ graph: Graph) {
        for slot in 0..<maxEffects {
            if let m = graph.effect(slot) {
                setEffectMachine(m)
            } else {
                setEffect(slot: slot, kind: nil)
                setEffectState(slot: slot, muted: false, bypassed: false)
            }
        }
        setRouting(graph)
        setMasterVolume(graph.masterVolume)
        for slot in 0..<maxLFOs { setLFO(slot: slot, graph.lfo(slot), in: graph) }
    }

    // MARK: LFO

    public func setLFO(slot: Int, _ lfo: LFO?, in graph: Graph) {
        if var core = lfo?.core(in: graph) {
            mk_set_lfo(pointer, Int32(slot), &core)
        } else {
            mk_set_lfo(pointer, Int32(slot), nil)
        }
    }

    public func lfoValue(slot: Int) -> Float { mk_get_lfo_value(pointer, Int32(slot)) }

    /// Vom LFO gerade bewegte Spur-Regler einer Gruppe (nil = nicht moduliert)
    public func trackMod(track: Int, space: ModSpace) -> [Float?] {
        var v = [Float](repeating: 0, count: Int(MK_MOD_SPACE_MAX_PARAMS))
        let mask = v.withUnsafeMutableBufferPointer {
            mk_get_track_mod(pointer, Int32(track), Int32(space.rawValue), $0.baseAddress)
        }
        return v.indices.map { mask & (1 << UInt32($0)) != 0 ? v[$0] : nil }
    }

    public func trigger(track: Int, velocity: Float, pitch: Float = 0) {
        mk_trigger(pointer, Int32(track), velocity, pitch)
    }

    public func position(track: Int) -> Int { Int(mk_get_track_position(pointer, Int32(track))) }
    public var rowCounter: Int64 { mk_get_row_counter(pointer) }
    public var peak: Float { mk_get_peak(pointer) }
    public func peak(node: NodeID) -> Float { node.isAudio ? mk_get_node_peak(pointer, node.coreIndex) : 0 }
    public func allPeaks() -> [Float] { (0..<Int(MK_NODE_COUNT)).map { mk_get_node_peak(pointer, Int32($0)) } }
    public func effectActive(slot: Int) -> Bool { mk_get_effect_active(pointer, Int32(slot)) != 0 }

    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        mk_engine_render(pointer, left, right, Int32(frames))
    }

    /// Überträgt ein ganzes Pattern mit einem einzigen Kommando.
    public func setPattern(track: Int, index: Int, _ pattern: TrackPattern) {
        let cells = TrackPattern.normalized(pattern.cells).map(\.coreCell)
        cells.withUnsafeBufferPointer {
            mk_set_pattern(pointer, Int32(track), Int32(index), $0.baseAddress, Int32(pattern.length))
        }
    }

    public func setBank(track: Int, _ bank: [TrackPattern]) {
        for (i, p) in bank.enumerated() { setPattern(track: track, index: i, p) }
        for i in bank.count..<max(bank.count, sentPatternCount[track]) {
            mk_set_pattern(pointer, Int32(track), Int32(i), nil, 16)
        }
        sentPatternCount[track] = bank.count
    }

    public func setEditPattern(track: Int, _ index: Int) { mk_set_edit_pattern(pointer, Int32(track), Int32(index)) }

    public func setSong(_ song: Song) {
        for t in 0..<maxTracks { setSongTrack(t, song) }
        for slot in 0..<maxEffects { setEffectSong(slot: slot, song) }
        setLoop(song)
        setTempo(song)
    }

    private var sentTempo = [Float](repeating: 0, count: maxBars)

    /// Tempo-Verlauf übertragen (nur geänderte Takte)
    public func setTempo(_ song: Song) {
        for (bar, bpm) in song.tempoMap.enumerated() where sentTempo[bar] != bpm {
            mk_set_bar_tempo(pointer, Int32(bar), bpm)
            sentTempo[bar] = bpm
        }
    }

    public func setTrackVolume(track: Int, _ value: Float) { mk_set_track_volume(pointer, Int32(track), value) }

    /// Eine Arrangement-Spur übertragen (Instrument oder Effekt)
    public func setSongLane(_ lane: Int, _ song: Song) {
        if let slot = effectSlot(lane: lane) { setEffectSong(slot: slot, song) } else { setSongTrack(lane, song) }
    }

    public func setSongTrack(_ track: Int, _ song: Song) {
        let (patterns, starts) = song.resolved(track: track)
        patterns.withUnsafeBufferPointer { p in
            starts.withUnsafeBufferPointer { s in mk_set_song_track(pointer, Int32(track), p.baseAddress, s.baseAddress) }
        }
    }

    public func setLoop(_ song: Song) { mk_set_loop(pointer, Int32(song.loopStart), Int32(song.loopEnd)) }
    public func setPlayMode(_ mode: PlayMode) { mk_set_play_mode(pointer, mode == .song ? 1 : 0) }
    public func setStartBar(_ bar: Int) { mk_set_start_bar(pointer, Int32(bar)) }
    public func playingPattern(track: Int) -> Int { Int(mk_get_playing_pattern(pointer, Int32(track))) }
    public var songRow: Int64 { mk_get_song_row(pointer) }

    public func setVoice(track: Int, _ voice: Voice) {
        setTrackVolume(track: track, voice.volume)
        for p in TrackParam.allCases { setParam(track: track, p, voice[p]) }
        for p in SlicerParam.allCases { setSlicerParam(track: track, p, voice[p]) }
        for p in BassParam.allCases { setBassParam(track: track, p, voice[p]) }
        for p in PolyParam.allCases { setPolyParam(track: track, p, voice[p]) }
        for p in SpeechParam.allCases { setSpeechParam(track: track, p, voice[p]) }
        for p in BrassParam.allCases { setBrassParam(track: track, p, voice[p]) }
        for g in Generator.allCases where g.synthKey != nil {
            for (i, v) in voice.synthValues(g).enumerated() {
                mk_set_gen_param(pointer, Int32(track), Int32(g.rawValue), Int32(i), v)
            }
        }
        setSpeech(track: track, voice.speechClip)
        setRoboText(track: track, voice.robo ?? Phonemizer.defaultText)
        setVariation(track: track, voice.variation)
        setGenerator(track: track, voice.generator)
        setSample(track: track, voice.sample)
    }

    // MARK: Slicer

    public func setGenerator(track: Int, _ generator: Generator) {
        mk_set_track_generator(pointer, Int32(track), Int32(generator.rawValue))
    }

    public func setVariation(track: Int, _ amount: Float) {
        mk_set_track_variation(pointer, Int32(track), amount)
    }

    public func setPolyParam(track: Int, _ param: PolyParam, _ value: Float) {
        mk_set_poly_param(pointer, Int32(track), Int32(param.rawValue), value)
    }

    public func setSynthParam(track: Int, _ param: SynthParam, _ value: Float) {
        mk_set_gen_param(pointer, Int32(track), Int32(param.generator.rawValue), Int32(param.index), value)
    }

    public func setBrassParam(track: Int, _ param: BrassParam, _ value: Float) {
        mk_set_brass_param(pointer, Int32(track), Int32(param.rawValue), value)
    }

    public func setSpeechParam(track: Int, _ param: SpeechParam, _ value: Float) {
        mk_set_speech_param(pointer, Int32(track), Int32(param.rawValue), value)
    }

    /// Überträgt die gesprochene Aufnahme mit Wortanfängen (nur wenn sie sich geändert hat)
    /// Sprachcomputer: Text in Laute zerlegen und dem Kern geben (nur wenn er sich geändert hat)
    public func setRoboText(track: Int, _ text: String) {
        guard loadedRobo[track] != text else { return }
        loadedRobo[track] = text
        let list = Phonemizer.phonemes(text)
        let codes = list.map(\.code.rawValue), flags = list.map(\.flags.rawValue)
        // Lautschrift englischer Wörter (C-Strings, nach dem Aufruf wieder freigegeben)
        let ipa: [UnsafeMutablePointer<CChar>?] = list.map { $0.ipa.isEmpty ? nil : strdup($0.ipa) }
        defer { ipa.forEach { free($0) } }
        codes.withUnsafeBufferPointer { c in
            flags.withUnsafeBufferPointer { f in
                ipa.map { UnsafePointer($0) }.withUnsafeBufferPointer { i in
                    mk_set_track_phonemes_ipa(pointer, Int32(track), c.baseAddress, f.baseAddress, i.baseAddress, Int32(list.count))
                }
            }
        }
    }

    public func setSpeech(track: Int, _ clip: SpeechClip?) {
        let audio = clip?.audio
        guard loadedSpeech[track] != audio?.id else { return }
        loadedSpeech[track] = audio?.id
        guard let audio, let clip else {
            mk_set_track_speech(pointer, Int32(track), nil, 0, 0, nil, 0)
            return
        }
        let samples = audio.floatChannels().left
        let starts = clip.words.map { Int32($0.start) }
        samples.withUnsafeBufferPointer { s in
            starts.withUnsafeBufferPointer { w in
                mk_set_track_speech(pointer, Int32(track), s.baseAddress, Int32(samples.count), audio.sampleRate,
                                    w.baseAddress, Int32(starts.count))
            }
        }
    }

    public func setBassParam(track: Int, _ param: BassParam, _ value: Float) {
        mk_set_bass_param(pointer, Int32(track), Int32(param.rawValue), value)
    }

    public func setSlicerParam(track: Int, _ param: SlicerParam, _ value: Float) {
        mk_set_slicer_param(pointer, Int32(track), Int32(param.rawValue), value)
    }

    public func setSample(track: Int, _ sample: Sample?) {
        guard loadedSamples[track] != sample?.id else { return }
        loadedSamples[track] = sample?.id
        guard let sample else {
            mk_set_track_sample(pointer, Int32(track), nil, nil, 0, 0)
            return
        }
        let (left, right) = sample.floatChannels()
        left.withUnsafeBufferPointer { l in
            if let right {
                right.withUnsafeBufferPointer { r in
                    mk_set_track_sample(pointer, Int32(track), l.baseAddress, r.baseAddress,
                                        Int32(left.count), sample.sampleRate)
                }
            } else {
                mk_set_track_sample(pointer, Int32(track), l.baseAddress, nil, Int32(left.count), sample.sampleRate)
            }
        }
    }

    public func auditionSlice(track: Int, slice: Int, velocity: Float = 0.75) {
        mk_audition_slice(pointer, Int32(track), Int32(slice), velocity)
    }

    public func playingSlice(track: Int) -> Int { Int(mk_get_slicer_slice(pointer, Int32(track))) }

    /// Überträgt den kompletten Projektzustand in den Kern.
    public func load(_ project: Project) {
        setBPM(project.bpm)
        setSwing(project.swing)
        for t in 0..<maxTracks {
            setBank(track: t, project.banks[t])
            setEditPattern(track: t, project.editPatterns[t])
            setVoice(track: t, project.voices[t])
            setActive(track: t, active: project.isAudible(t))
        }
        loadGraph(project.graph)
        setSong(project.song)
        setPlayMode(project.playMode)
        setStartBar(project.song.loopStart)
    }
}
