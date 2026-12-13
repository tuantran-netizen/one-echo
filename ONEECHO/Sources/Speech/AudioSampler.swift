import AVFoundation
import Foundation

enum AudioSamplerError: LocalizedError {
    case unreadable
    case conversionUnavailable

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Không đọc được tệp âm thanh."
        case .conversionUnavailable: return "Không chuyển được định dạng âm thanh."
        }
    }
}

/// Reads audio in a memory-bounded way: an hour of speech never sits in RAM as
/// one buffer. The envelope walk keeps only one window at a time.
enum AudioSampler {
    static let analysisRate: Double = 16_000

    struct Envelope {
        var values: [Float]
        var windowSeconds: Double

        var duration: TimeInterval { Double(values.count) * windowSeconds }
    }

    static func envelope(url: URL, windowSeconds: Double = 0.05) throws -> Envelope {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let windowFrames = AVAudioFrameCount(max(1, windowSeconds * format.sampleRate))

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: windowFrames) else {
            throw AudioSamplerError.unreadable
        }

        let estimated = Int(file.length / AVAudioFramePosition(windowFrames)) + 4
        var values: [Float] = []
        values.reserveCapacity(max(16, estimated))

        var guardCounter = 0
        while guardCounter <= estimated {
            guardCounter += 1
            try file.read(into: buffer, frameCount: windowFrames)
            if buffer.frameLength == 0 { break }
            values.append(rootMeanSquare(buffer))
            if file.framePosition >= file.length { break }
        }

        guard !values.isEmpty else { throw AudioSamplerError.unreadable }
        return Envelope(values: values, windowSeconds: windowSeconds)
    }

    /// A mono 16 kHz slice, capped so feature extraction stays cheap no matter
    /// how long the region is.
    static func mono(
        url: URL,
        start: TimeInterval,
        duration: TimeInterval,
        limitSeconds: Double = 1.8
    ) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let sourceFormat = file.processingFormat

        let wanted = max(0.05, min(duration, limitSeconds))
        let startFrame = AVAudioFramePosition(max(0, start) * sourceFormat.sampleRate)
        file.framePosition = min(startFrame, file.length)

        let capacity = AVAudioFrameCount(wanted * sourceFormat.sampleRate)
        guard capacity > 0,
              let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: capacity) else {
            throw AudioSamplerError.unreadable
        }

        try file.read(into: input, frameCount: capacity)
        guard input.frameLength > 0 else { return [] }

        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: analysisRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: sourceFormat, to: outputFormat) else {
            throw AudioSamplerError.conversionUnavailable
        }

        let ratio = analysisRate / sourceFormat.sampleRate
        let estimated = AVAudioFrameCount(Double(input.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: estimated) else {
            throw AudioSamplerError.unreadable
        }

        var captured: NSError?
        var supplied = false
        let status = converter.convert(to: output, error: &captured) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .endOfStream
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }

        if let captured { throw captured }
        guard status != .error, let channel = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }

    // MARK: - Internals

    private static func rootMeanSquare(_ buffer: AVAudioPCMBuffer) -> Float {
        let length = Int(buffer.frameLength)
        guard length > 0 else { return 0 }

        if let channels = buffer.floatChannelData {
            let data = channels[0]
            var sum: Float = 0
            for index in 0..<length {
                let value = data[index]
                sum += value * value
            }
            return (sum / Float(length)).squareRoot()
        }

        if let channels = buffer.int16ChannelData {
            let data = channels[0]
            var sum: Float = 0
            for index in 0..<length {
                let value = Float(data[index]) / 32_768
                sum += value * value
            }
            return (sum / Float(length)).squareRoot()
        }

        return 0
    }
}
