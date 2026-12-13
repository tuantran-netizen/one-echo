import AVFoundation
import Foundation

/// Converts captured or file audio into the format a speech module asks for.
/// Lifted from Apple's SpeechAnalyzer sample: `primeMethod = .none` because a
/// primed converter shifts every buffer's timestamp, and the transcriber uses
/// those timestamps to attach `audioTimeRange` to the words it emits.
final class BufferConverter {
    enum ConversionError: LocalizedError {
        case failedToCreateConverter
        case failedToCreateBuffer
        case conversionFailed(NSError?)

        var errorDescription: String? {
            switch self {
            case .failedToCreateConverter: return "Không tạo được bộ chuyển định dạng âm thanh."
            case .failedToCreateBuffer: return "Không tạo được bộ đệm âm thanh."
            case .conversionFailed: return "Không chuyển được định dạng âm thanh."
            }
        }
    }

    private var converter: AVAudioConverter?

    func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let inputFormat = buffer.format
        if inputFormat == format { return buffer }

        if converter == nil || converter?.outputFormat != format {
            converter = AVAudioConverter(from: inputFormat, to: format)
            converter?.primeMethod = .none
        }

        guard let converter else { throw ConversionError.failedToCreateConverter }

        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up))
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: max(1, capacity)) else {
            throw ConversionError.failedToCreateBuffer
        }

        var captured: NSError?
        var consumed = false
        let status = converter.convert(to: output, error: &captured) { _, inputStatus in
            // The closure can be asked more than once but only ever has one buffer to give.
            inputStatus.pointee = consumed ? .noDataNow : .haveData
            return consumed ? nil : buffer
        }

        if status == .error { throw ConversionError.conversionFailed(captured) }
        return output
    }
}
