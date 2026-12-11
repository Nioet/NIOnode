import AVFoundation
import DSPCore

/// Verbindet den DSP-Kern mit dem Audio-Ausgang des Geräts.
public final class AudioEngine {
    public let core: CoreHandle
    private let engine = AVAudioEngine()
    private var configObserver: NSObjectProtocol?

    public init() {
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = hardwareRate > 0 ? hardwareRate : 48_000
        core = CoreHandle(sampleRate: sampleRate)

        let pointer = core.pointer
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return noErr }
            mk_engine_render(pointer, left, right, Int32(frameCount))
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)

        // Ausgabegerät gewechselt (z. B. Kopfhörer) -> Engine neu starten
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            try? self?.start()
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        engine.stop()
    }

    public func start() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)
        #endif
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    public func stop() { engine.stop() }
}
