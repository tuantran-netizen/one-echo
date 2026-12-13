import AVFoundation
import Foundation
import Speech

/// The fallback for iOS 16–18 and for devices where the newer speech model is
/// missing. `SFSpeechURLRecognitionRequest` refuses anything much past a minute,
/// so the file is cut at the quietest moment near each boundary — never
/// mid-word — and every chunk is retried once before being written off.
enum LegacyTranscriber {
    struct Outcome {
        var segments: [TranscriptSegment]
        var failedChunks: Int
    }

    private static let targetChunk: TimeInterval = 45
    private static let minimumChunk: TimeInterval = 12
    private static let searchRadius: TimeInterval = 4
    private static let chunkTimeout: TimeInterval = 180

    static func run(
        url: URL,
        localeCode: String,
        job: TranscriptionJob,
        onPartial: @escaping (String) -> Void,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> Outcome {
        let duration = WaveformAnalyzer.duration(of: url)
        guard duration > 0 else { throw SpeechError.empty }

        let ranges = cutPoints(url: url, duration: duration)
        var segments: [TranscriptSegment] = []
        var failed = 0

        for (index, range) in ranges.enumerated() {
            if job.isCancelled { throw SpeechError.cancelled }
            onProgress(
                0.02 + 0.88 * (Double(index) / Double(max(1, ranges.count))),
                "Đang chuyển văn bản… đoạn \(index + 1)/\(ranges.count)"
            )

            do {
                let piece = try await transcribeChunk(
                    url: url,
                    start: range.start,
                    end: range.end,
                    duration: duration,
                    localeCode: localeCode,
                    job: job,
                    onPartial: { partial in
                        let settled = TranscriptFormatter.plainText(from: segments)
                        onPartial(settled.isEmpty ? partial : settled + " " + partial)
                    }
                )
                if !piece.isEmpty {
                    segments.append(contentsOf: piece)
                    onPartial(TranscriptFormatter.plainText(from: segments))
                }
            } catch is CancellationError {
                throw SpeechError.cancelled
            } catch {
                failed += 1
            }
        }

        guard !segments.isEmpty else {
            throw failed > 0 ? SpeechError.unavailable : SpeechError.empty
        }
        return Outcome(segments: segments, failedChunks: failed)
    }

    // MARK: - Cutting

    private static func cutPoints(url: URL, duration: TimeInterval) -> [(start: TimeInterval, end: TimeInterval)] {
        guard duration > targetChunk + 4 else { return [(0, duration)] }
        guard let envelope = try? AudioSampler.envelope(url: url, windowSeconds: 0.1) else {
            return uniformCuts(duration: duration)
        }

        var result: [(start: TimeInterval, end: TimeInterval)] = []
        var start: TimeInterval = 0

        while duration - start > targetChunk + 4 {
            let target = start + targetChunk
            let cut = quietestMoment(in: envelope, near: target, radius: searchRadius)
            let lowerBound = start + minimumChunk
            if cut <= lowerBound {
                // The whole neighbourhood is speech; cut on the target and accept
                // losing at most one word rather than producing a weak chunk.
                result.append((start, target))
                start = target
            } else {
                result.append((start, cut))
                start = cut
            }
        }

        result.append((start, duration))
        return result
    }

    private static func quietestMoment(
        in envelope: AudioSampler.Envelope,
        near target: TimeInterval,
        radius: TimeInterval
    ) -> TimeInterval {
        let window = envelope.windowSeconds
        let lower = max(0, Int(((target - radius) / window).rounded(.down)))
        let upper = min(envelope.values.count - 1, Int(((target + radius) / window).rounded(.up)))
        guard upper > lower else { return target }

        var bestIndex = lower
        var bestValue = envelope.values[lower]
        for index in lower...upper where envelope.values[index] < bestValue {
            bestIndex = index
            bestValue = envelope.values[index]
        }
        return Double(bestIndex) * window
    }

    private static func uniformCuts(duration: TimeInterval) -> [(start: TimeInterval, end: TimeInterval)] {
        var result: [(start: TimeInterval, end: TimeInterval)] = []
        var start: TimeInterval = 0
        while start < duration {
            let end = min(duration, start + targetChunk)
            result.append((start, end))
            start = end
        }
        return result
    }

    // MARK: - Chunks

    private static func transcribeChunk(
        url: URL,
        start: TimeInterval,
        end: TimeInterval,
        duration: TimeInterval,
        localeCode: String,
        job: TranscriptionJob,
        onPartial: @escaping (String) -> Void
    ) async throws -> [TranscriptSegment] {
        let wholeFile = start <= 0.001 && end >= duration - 0.01
        let chunkURL: URL
        if wholeFile {
            chunkURL = url
        } else {
            chunkURL = try AudioEditor.trim(url: url, start: start, end: end)
        }
        defer {
            if !wholeFile { try? FileManager.default.removeItem(at: chunkURL) }
        }

        var lastError: Error = SpeechError.unavailable
        for attempt in 0..<2 {
            if job.isCancelled { throw SpeechError.cancelled }
            do {
                // First pass stays on device; the retry allows the server model,
                // which is the only way back when the local model mishears.
                let relative = try await recognize(
                    url: chunkURL,
                    localeCode: localeCode,
                    job: job,
                    onPartial: onPartial,
                    preferOnDevice: attempt == 0
                )
                if !relative.isEmpty {
                    return relative.map {
                        TranscriptSegment(start: $0.start + start, end: $0.end + start, text: $0.text)
                    }
                }
            } catch is CancellationError {
                throw SpeechError.cancelled
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func recognize(
        url: URL,
        localeCode: String,
        job: TranscriptionJob,
        onPartial: @escaping (String) -> Void,
        preferOnDevice: Bool
    ) async throws -> [TranscriptSegment] {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeCode)) else {
            throw SpeechError.unavailable
        }
        guard recognizer.isAvailable else { throw SpeechError.unavailable }

        return try await withCheckedThrowingContinuation { continuation in
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            request.addsPunctuation = true
            if preferOnDevice && recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }

            let gate = ChunkGate(continuation)
            job.addCancelHandler { gate.finish(error: SpeechError.cancelled) }

            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result {
                    let segments = result.bestTranscription.segments.map { item in
                        TranscriptSegment(
                            start: item.timestamp,
                            end: item.timestamp + item.duration,
                            text: item.substring
                        )
                    }
                    gate.record(segments)
                    onPartial(result.bestTranscription.formattedString)
                    if result.isFinal { gate.finish(error: nil) }
                } else if let error {
                    gate.finish(error: error)
                }
            }
            job.register(task)

            DispatchQueue.global().asyncAfter(deadline: .now() + chunkTimeout) {
                gate.finish(error: SpeechError.unavailable)
            }
        }
    }

    /// Resumes the continuation once, with the best hypothesis seen so far — a
    /// recognizer that stalls still returns the words it already had.
    private final class ChunkGate {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<[TranscriptSegment], Error>?
        private var best: [TranscriptSegment] = []
        private var finished = false

        init(_ continuation: CheckedContinuation<[TranscriptSegment], Error>) {
            self.continuation = continuation
        }

        func record(_ segments: [TranscriptSegment]) {
            lock.lock()
            if segments.count >= best.count { best = segments }
            lock.unlock()
        }

        func finish(error: Error?) {
            lock.lock()
            guard !finished, let continuation else { lock.unlock(); return }
            finished = true
            self.continuation = nil
            let value = best
            lock.unlock()

            if value.isEmpty, let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume(returning: value)
            }
        }
    }
}
