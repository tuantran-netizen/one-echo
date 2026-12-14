import AVFoundation
import Foundation
import Speech

enum SpeechError: LocalizedError {
    case notAuthorized
    case unavailable
    case cancelled
    case empty
    case noModel

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "Chưa có quyền Nhận dạng giọng nói."
        case .unavailable: return "Nhận dạng giọng nói tạm thời không khả dụng."
        case .cancelled: return "Đã huỷ chuyển văn bản."
        case .empty: return "Không nghe thấy giọng nói trong bản ghi."
        case .noModel: return "Máy chưa có mô hình nhận dạng cho ngôn ngữ này."
        }
    }
}

final class TranscriptionJob {
    private let lock = NSLock()
    private var tasks: [SFSpeechRecognitionTask] = []
    private var cancelHandlers: [() -> Void] = []
    private var cancelled = false
    var work: Task<Void, Never>?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func register(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        if cancelled {
            lock.unlock()
            task.cancel()
            return
        }
        tasks.append(task)
        lock.unlock()
    }

    func addCancelHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        if cancelled {
            lock.unlock()
            handler()
            return
        }
        cancelHandlers.append(handler)
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let pending = tasks
        let handlers = cancelHandlers
        tasks = []
        cancelHandlers = []
        lock.unlock()
        pending.forEach { $0.cancel() }
        handlers.forEach { $0() }
        work?.cancel()
    }
}

struct TranscriptionOutput {
    var segments: [TranscriptSegment]
    var speakerCount: Int
    var engine: String
    var failedChunks: Int
    var text: String
    /// Language the recogniser actually heard, as a SpeechLanguage code when it
    /// maps to one (Whisper answers with a bare subtag such as "vi").
    var language: String
}

/// Picks the best available engine, then optionally labels speakers.
///
/// Three engines, in order of how much acoustic disorder they survive:
/// Whisper over Core ML when its model is on disk, Apple's `SpeechAnalyzer` on
/// iOS 26 (whole file, no duration ceiling), and `SFSpeechURLRecognitionRequest`
/// (tops out near a minute per request and has to be chunked).
enum Transcriber {
    static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        default:
            return false
        }
    }

    static func transcribe(
        url: URL,
        locale: String,
        separateSpeakers: Bool,
        useNeural: Bool,
        neuralModel: WhisperModelSize,
        autoDetectLanguage: Bool,
        onPartial: @escaping (String) -> Void,
        onProgress: @escaping (Double, String) -> Void,
        onFinish: @escaping (Result<TranscriptionOutput, Error>) -> Void
    ) -> TranscriptionJob {
        let job = TranscriptionJob()

        job.work = Task.detached(priority: .userInitiated) {
            do {
                guard FileManager.default.fileExists(atPath: url.path) else { throw SpeechError.empty }

                // Every engine downstream reads the cleaned file. Recognising the
                // raw capture was leaving words on the table: on the muffled
                // capture this app was built to beat, the same model heard 208
                // words of the original and 278 of the filtered one.
                onProgress(0.005, "Đang làm sạch âm thanh…")
                let cleaned = AudioPreprocessor.prepare(url: url)
                defer {
                    if let cleaned { try? FileManager.default.removeItem(at: cleaned) }
                }
                let analysisURL = cleaned ?? url

                var segments: [TranscriptSegment] = []
                var engine = "Apple Speech"
                var failedChunks = 0
                var speakerCount = 0
                var heard = locale
                var usedNeural = false

                if useNeural {
                    onProgress(0.01, "Đang chuẩn bị…")
                    let relay = ProgressRelay { fraction, label in
                        onProgress(0.01 + min(max(fraction, 0), 1) * 0.9, label)
                    }
                    do {
                        let outcome = try await WhisperEngine.shared.transcribe(
                            url: analysisURL,
                            languageCode: autoDetectLanguage ? nil : locale,
                            model: neuralModel,
                            labelSpeakers: separateSpeakers,
                            onProgress: { fraction, label in relay.send(fraction, label) }
                        )
                        segments = outcome.segments
                        speakerCount = outcome.speakerCount
                        engine = outcome.engine
                        heard = SpeechLanguage.code(matching: outcome.language, fallback: locale)
                        usedNeural = true
                    } catch {
                        if job.isCancelled { throw SpeechError.cancelled }
                        // No model, no network, or a Core ML failure: the on-device
                        // Apple engine still has to produce something.
                        onProgress(0.01, "Đang chuyển sang bộ nhận dạng của máy…")
                    }
                }

                if !usedNeural {
                    guard await authorize() else { throw SpeechError.notAuthorized }

                    // Whisper detects the language while it decodes; Apple's
                    // recogniser has to be told, so it gets probed first.
                    if autoDetectLanguage {
                        onProgress(0.03, "Đang nhận diện ngôn ngữ…")
                        if let detected = await LanguageDetector.detect(url: analysisURL, preferred: heard) {
                            heard = detected
                        }
                    }

                    onProgress(0.02, "Đang chuẩn bị…")

                    var usedAnalyzer = false
                    if await SpeechEngineSelector.analyzerSupports(localeCode: heard) {
                        if #available(iOS 26.0, *) {
                            do {
                                let outcome = try await AnalyzerTranscriber.run(
                                    url: analysisURL,
                                    localeCode: heard,
                                    job: job,
                                    onPartial: onPartial,
                                    onProgress: { fraction, message in
                                        onProgress(0.02 + min(max(fraction, 0), 1) * 0.88, message)
                                    }
                                )
                                segments = outcome.segments
                                engine = outcome.engine
                                usedAnalyzer = true
                            } catch {
                                // Falls through to the legacy engine; the store keeps
                                // whatever partial text already reached the screen.
                                if job.isCancelled { throw SpeechError.cancelled }
                                usedAnalyzer = false
                            }
                        }
                    }

                    if !usedAnalyzer {
                        let outcome = try await LegacyTranscriber.run(
                            url: analysisURL,
                            localeCode: heard,
                            job: job,
                            onPartial: onPartial,
                            onProgress: onProgress
                        )
                        segments = outcome.segments
                        failedChunks = outcome.failedChunks
                    }
                }

                if job.isCancelled { throw SpeechError.cancelled }

                // Whisper labels speakers itself; the acoustic splitter only runs
                // when it could not, or when Apple's engine did the text.
                if separateSpeakers, speakerCount == 0, segments.count >= 4 {
                    onProgress(0.94, "Đang tách người nói…")
                    let outcome = Diarizer.separate(segments: segments, audio: analysisURL)
                    segments = outcome.segments
                    speakerCount = outcome.speakerCount
                }

                let text = TranscriptFormatter.plainText(from: segments)
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SpeechError.empty
                }

                onProgress(1, "Xong")
                onFinish(.success(TranscriptionOutput(
                    segments: segments,
                    speakerCount: speakerCount,
                    engine: engine,
                    failedChunks: failedChunks,
                    text: text,
                    language: heard
                )))
            } catch {
                onFinish(.failure(error))
            }
        }

        return job
    }
}
