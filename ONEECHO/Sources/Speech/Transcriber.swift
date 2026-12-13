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
}

/// Picks the best available engine, then optionally labels speakers.
///
/// Two engines, because Apple shipped a new one: `SpeechAnalyzer` on iOS 26
/// handles a whole file with no duration ceiling, and the older
/// `SFSpeechURLRecognitionRequest` tops out near a minute per request and has to
/// be chunked.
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
        onPartial: @escaping (String) -> Void,
        onProgress: @escaping (Double, String) -> Void,
        onFinish: @escaping (Result<TranscriptionOutput, Error>) -> Void
    ) -> TranscriptionJob {
        let job = TranscriptionJob()

        job.work = Task.detached(priority: .userInitiated) {
            do {
                guard await authorize() else { throw SpeechError.notAuthorized }
                guard FileManager.default.fileExists(atPath: url.path) else { throw SpeechError.empty }
                onProgress(0.01, "Đang chuẩn bị…")

                var segments: [TranscriptSegment] = []
                var engine = "legacy"
                var failedChunks = 0
                var usedAnalyzer = false

                if await SpeechEngineSelector.analyzerSupports(localeCode: locale) {
                    if #available(iOS 26.0, *) {
                        do {
                            let outcome = try await AnalyzerTranscriber.run(
                                url: url,
                                localeCode: locale,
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
                        url: url,
                        localeCode: locale,
                        job: job,
                        onPartial: onPartial,
                        onProgress: onProgress
                    )
                    segments = outcome.segments
                    failedChunks = outcome.failedChunks
                }

                if job.isCancelled { throw SpeechError.cancelled }

                var speakerCount = 0
                if separateSpeakers, segments.count >= 4 {
                    onProgress(0.93, "Đang tách người nói…")
                    let outcome = Diarizer.separate(segments: segments, audio: url)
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
                    text: text
                )))
            } catch {
                onFinish(.failure(error))
            }
        }

        return job
    }
}
