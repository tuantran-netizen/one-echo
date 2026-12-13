import AVFoundation
import Foundation

enum AudioEditorError: LocalizedError {
    case unreadable
    case emptySelection
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Không đọc được tệp âm thanh."
        case .emptySelection: return "Đoạn chọn quá ngắn."
        case .writeFailed: return "Không ghi được tệp kết quả."
        }
    }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case m4aHigh
    case m4aSmall
    case wav
    case aifc
    case mp4

    var id: String { rawValue }

    var title: String {
        switch self {
        case .m4aHigh: return "M4A · Chất lượng cao"
        case .m4aSmall: return "M4A · Nhẹ để gửi"
        case .wav: return "WAV · Không nén"
        case .aifc: return "AIFC · Âm thanh AIFF"
        case .mp4: return "MP4 · AAC trong MP4"
        }
    }

    var detail: String {
        switch self {
        case .m4aHigh: return "192 kbps · tốt nhất để nghe lại"
        case .m4aSmall: return "64 kbps · nhẹ để gửi qua tin nhắn"
        case .wav: return "16-bit PCM · dùng cho phần mềm dựng"
        case .aifc: return "16-bit PCM trong AIFC · cho máy Apple cũ"
        case .mp4: return "128 kbps · dùng cho công cụ chỉ nhận MP4"
        }
    }

    var fileExtension: String {
        switch self {
        case .m4aHigh, .m4aSmall: return "m4a"
        case .wav: return "wav"
        case .aifc: return "aifc"
        case .mp4: return "mp4"
        }
    }

    var bitrate: Int {
        switch self {
        case .m4aHigh: return 192_000
        case .m4aSmall: return 64_000
        case .mp4: return 128_000
        case .wav, .aifc: return 0
        }
    }
}

enum AudioEditor {
    // MARK: - Trim / cut

    static func trim(url: URL, start: TimeInterval, end: TimeInterval) throws -> URL {
        let source = try AVAudioFile(forReading: url)
        let format = source.processingFormat
        let startFrame = AVAudioFramePosition(max(0, start) * format.sampleRate)
        let endFrame = min(source.length, AVAudioFramePosition(max(0, end) * format.sampleRate))
        guard endFrame - startFrame > 1_000 else { throw AudioEditorError.emptySelection }

        let output = LibraryPaths.uniqueExportURL(extension: "m4a")
        let destination = try makeAACWriter(at: output, like: format, bitrate: 160_000)
        try copy(from: source, startFrame: startFrame, endFrame: endFrame, to: destination)
        return output
    }

    /// Removes [start, end) and keeps everything before and after it.
    static func cut(url: URL, start: TimeInterval, end: TimeInterval) throws -> URL {
        let source = try AVAudioFile(forReading: url)
        let format = source.processingFormat
        let startFrame = max(0, AVAudioFramePosition(start * format.sampleRate))
        let endFrame = min(source.length, AVAudioFramePosition(end * format.sampleRate))
        guard endFrame > startFrame else { throw AudioEditorError.emptySelection }
        guard !(startFrame == 0 && endFrame == source.length) else { throw AudioEditorError.emptySelection }

        let output = LibraryPaths.uniqueExportURL(extension: "m4a")
        let destination = try makeAACWriter(at: output, like: format, bitrate: 160_000)
        if startFrame > 0 {
            try copy(from: source, startFrame: 0, endFrame: startFrame, to: destination)
        }
        if endFrame < source.length {
            try copy(from: source, startFrame: endFrame, endFrame: source.length, to: destination)
        }
        return output
    }

    // MARK: - Enhance

    /// On-device cleanup: noise gate below the measured floor, then peak normalise.
    static func enhance(url: URL) throws -> URL {
        let source = try AVAudioFile(forReading: url)
        let format = source.processingFormat
        let window: AVAudioFrameCount = 4_096

        guard let probe = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: window) else {
            throw AudioEditorError.unreadable
        }

        var windows: [Float] = []
        var peak: Float = 0
        while true {
            do { try source.read(into: probe) } catch { throw AudioEditorError.unreadable }
            if probe.frameLength == 0 { break }
            guard let data = probe.floatChannelData else { break }
            let frames = Int(probe.frameLength)
            let channels = Int(format.channelCount)
            var sum: Float = 0
            for channel in 0..<channels {
                for i in 0..<frames {
                    let value = data[channel][i]
                    sum += value * value
                    if abs(value) > peak { peak = abs(value) }
                }
            }
            windows.append(sqrt(sum / Float(frames * channels)))
        }
        guard !windows.isEmpty else { throw AudioEditorError.unreadable }

        let sorted = windows.sorted()
        let floorIndex = max(0, Int(Double(sorted.count) * 0.12) - 1)
        let noiseFloor = sorted[floorIndex]
        let gate = max(noiseFloor * 1.9, 0.0012)
        let normalize: Float = peak > 0.002 ? min(3.0, 0.86 / peak) : 1

        let output = LibraryPaths.uniqueExportURL(extension: "m4a")
        let destination = try makeAACWriter(at: output, like: format, bitrate: 160_000)

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: window) else {
            throw AudioEditorError.unreadable
        }
        source.framePosition = 0
        var smoothed: Float = 1

        while true {
            do { try source.read(into: buffer) } catch { throw AudioEditorError.unreadable }
            if buffer.frameLength == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            let frames = Int(buffer.frameLength)
            let channels = Int(format.channelCount)

            var sum: Float = 0
            for channel in 0..<channels {
                for i in 0..<frames {
                    let value = data[channel][i]
                    sum += value * value
                }
            }
            let rms = sqrt(sum / Float(frames * channels))
            let target: Float = rms < gate ? 0.15 : 1
            smoothed = smoothed * 0.55 + target * 0.45
            let gain = smoothed * normalize

            for channel in 0..<channels {
                for i in 0..<frames {
                    data[channel][i] = max(-1, min(1, data[channel][i] * gain))
                }
            }
            try destination.write(from: buffer)
        }
        return output
    }

    // MARK: - Export

    static func export(url: URL, format: ExportFormat) throws -> URL {
        let source = try AVAudioFile(forReading: url)
        let audioFormat = source.processingFormat
        let output = LibraryPaths.uniqueExportURL(extension: format.fileExtension)

        let destination: AVAudioFile
        switch format {
        case .wav, .aifc:
            destination = try makePCMWriter(at: output, like: audioFormat)
        case .m4aHigh, .m4aSmall, .mp4:
            destination = try makeAACWriter(at: output, like: audioFormat, bitrate: format.bitrate)
        }

        try copy(from: source, startFrame: 0, endFrame: source.length, to: destination)
        return output
    }

    // MARK: - Helpers

    /// 16-bit linear PCM. The container follows the URL extension (wav or aifc),
    /// which is how AVAudioFile picks the file type.
    private static func makePCMWriter(at url: URL, like format: AVAudioFormat) throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        return try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: format.isInterleaved
        )
    }

    private static func makeAACWriter(at url: URL, like format: AVAudioFormat, bitrate: Int) throws -> AVAudioFile {
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVEncoderBitRateKey: bitrate,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue
        ]
        return try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: format.isInterleaved
        )
    }

    private static func copy(
        from source: AVAudioFile,
        startFrame: AVAudioFramePosition,
        endFrame: AVAudioFramePosition,
        to destination: AVAudioFile
    ) throws {
        let format = source.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else {
            throw AudioEditorError.unreadable
        }
        source.framePosition = max(0, min(startFrame, source.length))
        var remaining = endFrame - startFrame
        while remaining > 0 {
            let request = AVAudioFrameCount(min(Int64(32_768), remaining))
            do {
                try source.read(into: buffer, frameCount: request)
            } catch {
                throw AudioEditorError.unreadable
            }
            if buffer.frameLength == 0 { break }
            try destination.write(from: buffer)
            remaining -= AVAudioFramePosition(buffer.frameLength)
        }
    }
}
