import AVFoundation
import Foundation
import NaturalLanguage
import Speech

/// What one recogniser heard when pointed at the probe.
private struct LanguageProbe: Sendable {
    var text: String
    var confidence: Double
}

/// Works out what language a recording is in before the Apple recogniser is
/// pointed at it. Whisper answers this itself; this exists for the path where no
/// model is on disk.
///
/// The trick is that a recogniser already knows how confident it is. Pointed at
/// the right language it returns words with high segment confidence; pointed at
/// the wrong one it returns either very few words or confident nonsense. Scoring
/// by words × confidence across a handful of candidates beats asking a language
/// identifier to guess from text alone, because the text does not exist yet.
enum LanguageDetector {
    private static let probeSeconds: Double = 22
    private static let probeTimeout: UInt64 = 30_000_000_000
    private static let minimumWords = 3

    /// Best matching code from `SpeechLanguage.supported`, or nil when the audio
    /// says nothing either way.
    static func detect(url: URL, preferred: String) async -> String? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return nil }
        guard let slice = makeSlice(url, seconds: probeSeconds) else { return nil }
        defer { try? FileManager.default.removeItem(at: slice) }

        var best: (code: String, score: Double, text: String)?

        for candidate in candidates(preferred: preferred) {
            guard !Task.isCancelled else { return nil }
            guard let outcome = await probe(slice, locale: candidate) else { continue }
            let words = wordCount(outcome.text)
            guard words >= minimumWords else { continue }
            let score = Double(words) * max(outcome.confidence, 0.05)
            if best == nil || score > (best?.score ?? 0) {
                best = (code: candidate, score: score, text: outcome.text)
            }
        }

        guard let best else { return nil }

        // The recogniser's own confidence is a weak signal on a bad capture, so
        // the words it produced get a second opinion from a proper language ID.
        if let refined = dominantLanguage(of: best.text),
           SpeechLanguage.supported.contains(where: { $0.code == refined }) {
            return refined
        }
        return best.code
    }

    // MARK: - Candidates

    /// The stored preference first, then the two the app is built around, then
    /// the device language — four recognitions at most, and only the ones this
    /// device can actually run offline.
    private static func candidates(preferred: String) -> [String] {
        let ordered = [preferred, "vi-VN", "en-US", SpeechLanguage.deviceDefault()]
        var seen = Set<String>()
        return ordered.compactMap { code in
            guard !seen.contains(code.uppercased()) else { return nil }
            seen.insert(code.uppercased())
            return SpeechLanguage.supported.contains(where: { $0.code == code }) ? code : nil
        }
    }

    // MARK: - Recognition

    /// A recogniser that never finalises would hang the whole transcription, so
    /// the probe is raced against a timer and the loser is abandoned.
    private static func probe(_ url: URL, locale: String) async -> LanguageProbe? {
        await withTaskGroup(of: LanguageProbe?.self) { group in
            group.addTask { await recognize(url, locale: locale) }
            group.addTask {
                try? await Task.sleep(nanoseconds: probeTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static func recognize(_ url: URL, locale: String) async -> LanguageProbe? {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
              recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { return nil }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
        request.addsPunctuation = false

        return await withCheckedContinuation { continuation in
            let box = ProbeResumeBox(continuation)
            let recognitionTask = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    box.finish(nil, failed: true)
                    return
                }
                guard let result, result.isFinal else { return }
                let segments = result.bestTranscription.segments
                let confidence = segments.isEmpty
                    ? 0
                    : Double(segments.reduce(Float(0)) { $0 + $1.confidence }) / Double(segments.count)
                box.finish(
                    LanguageProbe(text: result.bestTranscription.formattedString, confidence: confidence),
                    failed: false
                )
            }
            box.store(task: recognitionTask)
        }
    }

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).count
    }

    private static func dominantLanguage(of text: String) -> String? {
        guard text.count >= 24 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
        guard let top = hypotheses.max(by: { $0.value < $1.value }), top.value >= 0.5 else { return nil }

        let raw = top.key.rawValue
        guard let match = SpeechLanguage.supported.first(where: { $0.code.hasPrefix(raw + "-") }) else {
            return nil
        }
        return match.code
    }

    // MARK: - Slicing

    /// Recognition is far cheaper on a short probe, and the first twenty seconds
    /// are as representative as any other twenty.
    private static func makeSlice(_ url: URL, seconds: Double) -> URL? {
        guard let source = try? AVAudioFile(forReading: url) else { return nil }
        let sourceFormat = source.processingFormat
        let frames = min(source.length, AVAudioFramePosition(seconds * sourceFormat.sampleRate))
        guard frames > 0,
              let input = AVAudioPCMBuffer(
                pcmFormat: sourceFormat,
                frameCapacity: AVAudioFrameCount(frames)
              ) else { return nil }

        do {
            try source.read(into: input, frameCount: AVAudioFrameCount(frames))
        } catch {
            return nil
        }
        guard input.frameLength > 0 else { return nil }

        let destination = LibraryPaths.uniqueExportURL(extension: "wav")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: sourceFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        guard let writer = try? AVAudioFile(
            forWriting: destination,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        ) else { return nil }

        let output: AVAudioPCMBuffer
        if sourceFormat.channelCount == 1,
           let monoFormat = AVAudioFormat(
             commonFormat: .pcmFormatFloat32,
             sampleRate: sourceFormat.sampleRate,
             channels: 1,
             interleaved: false
           ),
           let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: input.frameLength),
           let sourceData = input.floatChannelData,
           let monoData = mono.floatChannelData {
            mono.frameLength = input.frameLength
            monoData[0].update(from: sourceData[0], count: Int(input.frameLength))
            output = mono
        } else {
            guard let monoFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sourceFormat.sampleRate,
                channels: 1,
                interleaved: false
              ),
              let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: input.frameLength),
              let sourceData = input.floatChannelData,
              let monoData = mono.floatChannelData else { return nil }

            mono.frameLength = input.frameLength
            let channels = Int(sourceFormat.channelCount)
            for index in 0..<Int(input.frameLength) {
                var sum: Float = 0
                for channel in 0..<channels { sum += sourceData[channel][index] }
                monoData[0][index] = sum / Float(channels)
            }
            output = mono
        }

        do {
            try writer.write(from: output)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        return destination
    }
}

/// A recognition task can deliver an error and a final result for the same
/// request; a continuation may only be resumed once.
private final class ProbeResumeBox {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<LanguageProbe?, Never>?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var settled = false

    init(_ continuation: CheckedContinuation<LanguageProbe?, Never>) {
        self.continuation = continuation
    }

    func store(task: SFSpeechRecognitionTask) {
        lock.lock()
        recognitionTask = task
        let done = settled
        lock.unlock()
        if done { task.cancel() }
    }

    func finish(_ probe: LanguageProbe?, failed: Bool) {
        lock.lock()
        guard !settled else {
            lock.unlock()
            return
        }
        settled = true
        let continuation = self.continuation
        let task = recognitionTask
        self.continuation = nil
        lock.unlock()

        task?.cancel()
        continuation?.resume(returning: failed ? nil : probe)
    }
}
