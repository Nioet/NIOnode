import AVFoundation
import Foundation

public enum WAVExporter {
    public enum ExportError: LocalizedError {
        case bufferAllocation
        public var errorDescription: String? { "Audiopuffer konnte nicht angelegt werden." }
    }

    /// Rendert das Projekt offline (schneller als Echtzeit) in eine 24-Bit-WAV-Datei.
    @discardableResult
    public static func render(project: Project, bars: Int, sampleRate: Double = 48_000,
                              tailSeconds: Double = 2, to destination: URL? = nil) throws -> URL {
        let core = CoreHandle(sampleRate: sampleRate, seed: 0xC0FFEE)
        core.load(project)
        core.setPlaying(true)

        let samplesPerRow = sampleRate * 60 / (Double(project.bpm) * Double(rowsPerBeat))
        let playFrames = Int((Double(max(bars, 1) * rowsPerBar) * samplesPerRow).rounded())
        let tailFrames = Int(tailSeconds * sampleRate)

        let url = destination ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("NIOnode-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]

        let chunk: AVAudioFrameCount = 4096
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk),
                  let channels = buffer.floatChannelData
            else { throw ExportError.bufferAllocation }

            func write(_ frames: Int) throws {
                var remaining = frames
                while remaining > 0 {
                    let n = min(Int(chunk), remaining)
                    buffer.frameLength = AVAudioFrameCount(n)
                    core.render(left: channels[0], right: channels[1], frames: n)
                    try file.write(from: buffer)
                    remaining -= n
                }
            }

            try write(playFrames)
            core.setPlaying(false)
            try write(tailFrames)
        }  // Datei wird hier geschlossen
        return url
    }
}
