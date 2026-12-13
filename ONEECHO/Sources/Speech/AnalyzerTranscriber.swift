import AVFoundation
import CoreMedia
import Foundation
import Speech

/// The iOS 26 path: `SpeechAnalyzer` consumes the whole file in one session, so
/// there is no per-request duration ceiling and no chunk stitching. That
/// ceiling is exactly what made long recordings stop halfway before.
@available(iOS 26.0, *)
enum AnalyzerTranscriber {
    struct Outcome {
        var segments: [TranscriptSegment]
        var engine: String
    }

    private static let feedChunk: AVAudioFrameCount = 8_192
    /// How long the tail of the results stream gets after finalize before the
    /// snapshot is taken.
    private static let tailGrace: UInt64 = 400_000_000

    /// Exact match first, then same-language. Apple publishes `vi-VN`, and a
    /// caller holding bare `vi` should still land on it.
    static func resolveLocale(_ code: String) async -> Locale? {
        let supported = await SpeechTranscriber.supportedLocales
        let wanted = Locale(identifier: code)
        let key = wanted.identifier(.bcp47)
        if let exact = supported.first(where: { $0.identifier(.bcp47) == key }) {
            return exact
        }
        let language = wanted.language.languageCode?.identifier
        guard let language else { return nil }
        return supported.first { $0.language.languageCode?.identifier == language }
    }

    static func supports(localeCode: String) async -> Bool {
        await resolveLocale(localeCode) != nil
    }

    static func run(
        url: URL,
        localeCode: String,
        job: TranscriptionJob,
        onPartial: @escaping (String) -> Void,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> Outcome {
        guard let resolved = await resolveLocale(localeCode) else {
            throw SpeechError.noModel
        }

        let transcriber = SpeechTranscriber(
            locale: resolved,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: [.audioTimeRange]
        )

        try await installAssets(for: transcriber, locale: resolved, onProgress: onProgress)
        if job.isCancelled { throw SpeechError.cancelled }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechError.unavailable
        }

        let (stream, builder) = AsyncStream<AnalyzerInput>.makeStream()
        let converter = BufferConverter()
        let box = SegmentBox()

        let collector = Task {
            var segments: [TranscriptSegment] = []
            do {
                for try await result in transcriber.results {
                    if result.isFinal {
                        segments.append(contentsOf: Self.segments(
                            from: result.text,
                            previousEnd: segments.last?.end ?? 0
                        ))
                        box.set(segments)
                        let settled = TranscriptFormatter.plainText(from: segments)
                        if !settled.isEmpty { onPartial(settled) }
                    } else {
                        let live = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                        let settled = TranscriptFormatter.plainText(from: segments)
                        if !live.isEmpty {
                            onPartial(settled.isEmpty ? live : settled + "\n\n" + live)
                        }
                    }
                }
            } catch {
                // Whatever arrived before the stream broke is still worth keeping.
            }
            box.set(segments)
        }

        job.addCancelHandler { builder.finish() }

        var failure: Error?
        do {
            try await analyzer.start(inputSequence: stream)
            try feed(
                url: url,
                format: analyzerFormat,
                converter: converter,
                builder: builder,
                job: job,
                onProgress: onProgress
            )
            builder.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            failure = error
            builder.finish()
        }

        // The results sequence is not guaranteed to close on its own, so this
        // never awaits it: give the tail a moment, then snapshot. Awaiting a
        // stream that stays open would hang the whole transcription.
        try? await Task.sleep(nanoseconds: tailGrace)
        collector.cancel()

        let segments = box.read()
        if let failure, segments.isEmpty { throw failure }
        if job.isCancelled { throw SpeechError.cancelled }
        guard !segments.isEmpty else { throw SpeechError.empty }

        return Outcome(segments: segments, engine: "speechanalyzer")
    }

    // MARK: - Audio feed

    private static func feed(
        url: URL,
        format: AVAudioFormat,
        converter: BufferConverter,
        builder: AsyncStream<AnalyzerInput>.Continuation,
        job: TranscriptionJob,
        onProgress: @escaping (Double, String) -> Void
    ) throws {
        let file = try AVAudioFile(forReading: url)
        let total = max(1, Double(file.length))

        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: feedChunk) else {
            throw SpeechError.unavailable
        }

        var lastReported = -1.0
        while file.framePosition < file.length {
            if job.isCancelled { throw SpeechError.cancelled }
            try file.read(into: buffer, frameCount: feedChunk)
            if buffer.frameLength == 0 { break }

            let converted = try converter.convert(buffer, to: format)
            builder.yield(AnalyzerInput(buffer: converted))

            let fraction = Double(file.framePosition) / total
            if fraction - lastReported >= 0.01 {
                lastReported = fraction
                onProgress(fraction, "Đang chuyển văn bản…")
            }
        }
    }

    // MARK: - Assets

    private static func installAssets(
        for transcriber: SpeechTranscriber,
        locale: Locale,
        onProgress: @escaping (Double, String) -> Void
    ) async throws {
        let installed = await SpeechTranscriber.installedLocales
        let target = locale.identifier(.bcp47)
        if installed.contains(where: { $0.identifier(.bcp47) == target }) { return }

        onProgress(0.01, "Đang tải mô hình nhận dạng…")
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
            return
        }
        try await request.downloadAndInstall()
    }

    // MARK: - Results

    /// Cuts a finalized passage into sentence-sized segments, keeping the audio
    /// time range each run carries so the diarizer can line up speakers.
    static func segments(from text: AttributedString, previousEnd: TimeInterval) -> [TranscriptSegment] {
        var result: [TranscriptSegment] = []
        var buffer = ""
        var segmentStart: TimeInterval?
        var cursorEnd = previousEnd

        for run in text.runs {
            let phrase = String(text[run.range].characters)
            let range = run.audioTimeRange
            let runStart = range?.start.seconds ?? cursorEnd
            let runEnd = range?.end.seconds ?? runStart

            if segmentStart == nil { segmentStart = runStart }
            if runEnd > cursorEnd { cursorEnd = runEnd }
            buffer += phrase

            while let boundary = sentenceBoundary(in: buffer) {
                let sentence = String(buffer[..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines)
                buffer = String(buffer[boundary...])
                if !sentence.isEmpty {
                    result.append(TranscriptSegment(
                        start: segmentStart ?? runStart,
                        end: cursorEnd,
                        text: sentence
                    ))
                }
                segmentStart = cursorEnd
            }
        }

        let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            result.append(TranscriptSegment(
                start: segmentStart ?? cursorEnd,
                end: cursorEnd,
                text: tail
            ))
        }
        return result
    }

    private static func sentenceBoundary(in text: String) -> String.Index? {
        guard !text.isEmpty else { return nil }
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "." || character == "!" || character == "?" || character == "…" {
                let next = text.index(after: index)
                // No break on "TP.HCM": a terminator followed directly by a
                // letter is an abbreviation, not a sentence end.
                if next == text.endIndex || text[next].isWhitespace {
                    if text.distance(from: text.startIndex, to: next) >= 2 { return next }
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// Holds the accumulated segments so the caller can take them without
    /// awaiting the results stream.
    private final class SegmentBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [TranscriptSegment] = []

        func set(_ segments: [TranscriptSegment]) {
            lock.lock()
            value = segments
            lock.unlock()
        }

        func read() -> [TranscriptSegment] {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }
}

/// Keeps the availability check in one place so the rest of the pipeline can
/// stay deployment-target clean.
enum SpeechEngineSelector {
    static func analyzerSupports(localeCode: String) async -> Bool {
        if #available(iOS 26.0, *) {
            return await AnalyzerTranscriber.supports(localeCode: localeCode)
        }
        return false
    }
}
