import AVFoundation
import Foundation

/// Ein Audio-Sample, das im Projekt eingebettet ist (16 Bit, max. 2 Kanäle) –
/// so reist es mit der Projektdatei, auch aufs iPhone.
public struct Sample: Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public let sampleRate: Double
    public let channels: Int
    /// Int16, little endian, Kanäle verschachtelt
    public let pcm: Data

    public static let maxSeconds: Double = 30

    public var frames: Int { pcm.count / (2 * channels) }
    public var duration: Double { Double(frames) / sampleRate }

    public init(name: String, sampleRate: Double, left: [Float], right: [Float]? = nil) {
        id = UUID()
        self.name = name
        self.sampleRate = sampleRate
        let stereo = right.map { $0.count == left.count && $0 != left } ?? false
        channels = stereo ? 2 : 1
        var ints = [Int16]()
        ints.reserveCapacity(left.count * channels)
        for i in 0..<left.count {
            ints.append(Self.int16(left[i]))
            if stereo, let right { ints.append(Self.int16(right[i])) }
        }
        pcm = ints.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static func int16(_ v: Float) -> Int16 {
        Int16((max(-1, min(1, v)) * 32767).rounded()).littleEndian
    }

    /// Kanäle als Float (rechts = nil bei mono).
    public func floatChannels() -> (left: [Float], right: [Float]?) {
        let n = frames, ch = channels
        var left = [Float](repeating: 0, count: n)
        var right: [Float]? = ch == 2 ? [Float](repeating: 0, count: n) : nil
        pcm.withUnsafeBytes { raw in
            let ints = raw.bindMemory(to: Int16.self)
            for i in 0..<n {
                left[i] = Float(Int16(littleEndian: ints[i * ch])) / 32767
                if ch == 2 { right![i] = Float(Int16(littleEndian: ints[i * ch + 1])) / 32767 }
            }
        }
        return (left, right)
    }

    /// Hüllkurve für die Wellenform-Anzeige: Spitzenwert (0...1) je Abschnitt.
    public func overview(buckets: Int) -> [Float] {
        let n = frames, ch = channels
        guard n > 0, buckets > 0 else { return [] }
        var result = [Float](repeating: 0, count: buckets)
        pcm.withUnsafeBytes { raw in
            let ints = raw.bindMemory(to: Int16.self)
            for b in 0..<buckets {
                let start = b * n / buckets, end = max(start + 1, (b + 1) * n / buckets)
                var peak: Int32 = 0
                var i = start
                let stride = max(1, (end - start) / 256)  // grob genügt
                while i < min(end, n) {
                    for c in 0..<ch { peak = max(peak, abs(Int32(Int16(littleEndian: ints[i * ch + c])))) }
                    i += stride
                }
                result[b] = Float(peak) / 32767
            }
        }
        return result
    }

    public static func == (a: Sample, b: Sample) -> Bool { a.id == b.id && a.name == b.name }

    public enum LoadError: LocalizedError {
        case unreadable, empty

        public var errorDescription: String? {
            switch self {
            case .unreadable: "Die Datei ist kein lesbares Audio."
            case .empty: "Die Datei enthält kein Audio."
            }
        }
    }

    /// Lädt WAV/AIFF/MP3/M4A/CAF. Längere Dateien werden nach `maxSeconds` abgeschnitten.
    public static func load(from url: URL) throws -> Sample {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw LoadError.unreadable }
        let format = file.processingFormat
        let maxFrames = AVAudioFrameCount(min(Double(file.length), maxSeconds * format.sampleRate))
        guard maxFrames > 1, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxFrames) else {
            throw LoadError.empty
        }
        do { try file.read(into: buffer, frameCount: maxFrames) } catch { throw LoadError.unreadable }
        guard let data = buffer.floatChannelData, buffer.frameLength > 1 else { throw LoadError.empty }
        let n = Int(buffer.frameLength)
        let left = Array(UnsafeBufferPointer(start: data[0], count: n))
        let right = format.channelCount > 1 ? Array(UnsafeBufferPointer(start: data[1], count: n)) : nil
        let name = url.deletingPathExtension().lastPathComponent
        return Sample(name: name, sampleRate: format.sampleRate, left: left, right: right)
    }
}
