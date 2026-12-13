import AVFoundation
import Foundation

/// Turns an audio file into a fixed number of normalised peak values for drawing.
enum WaveformAnalyzer {
    static func peaks(from url: URL, count: Int = 128) -> [Float] {
        guard count > 0, let file = try? AVAudioFile(forReading: url) else { return [] }
        let total = file.length
        guard total > 0 else { return [] }

        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
              let channels = Int(exactly: format.channelCount),
              channels > 0
        else { return [] }

        var buckets = [Float](repeating: 0, count: count)
        var position: AVAudioFramePosition = 0
        let scale = Double(count - 1) / Double(total)

        while position < total {
            do {
                try file.read(into: buffer)
            } catch {
                break
            }
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            guard let data = buffer.floatChannelData else { break }

            let step = max(1, frames / 256)
            var i = 0
            while i < frames {
                var sum: Float = 0
                for channel in 0..<channels {
                    sum += abs(data[channel][i])
                }
                let value = sum / Float(channels)
                let bucket = min(count - 1, max(0, Int(Double(position + AVAudioFramePosition(i)) * scale)))
                if value > buckets[bucket] { buckets[bucket] = value }
                i += step
            }
            position += AVAudioFramePosition(frames)
        }

        guard let peak = buckets.max(), peak > 0 else { return [] }
        return buckets.map { pow(min(1, $0 / peak), 0.62) }
    }

    static func duration(of url: URL) -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }
}
