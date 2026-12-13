import AVFoundation
import Foundation
import Speech

enum SpeechError: LocalizedError {
    case notAuthorized
    case unavailable
    case cancelled
    case empty

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "Chưa có quyền Nhận dạng giọng nói."
        case .unavailable: return "Nhận dạng giọng nói tạm thời không khả dụng."
        case .cancelled: return "Đã huỷ chuyển văn bản."
        case .empty: return "Không nghe thấy giọng nói trong bản ghi."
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

/// Speech recognition has a per-request duration ceiling, so long recordings are
/// sliced into chunks and stitched back together in order.
enum Transcriber {
    static let chunkSeconds: TimeInterval = 50
    private static let chunkTimeout: TimeInterval = 90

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
        onPartial: @escaping (String) -> Void,
        onFinish: @escaping (Result<String, Error>) -> Void
    ) -> TranscriptionJob {
        let job = TranscriptionJob()
        job.work = Task.detached(priority: .userInitiated) {
            do {
                guard await authorize() else { throw SpeechError.notAuthorized }
                let chunks = try makeChunks(for: url)
                var combined = ""

                for chunk in chunks {
                    if job.isCancelled { throw SpeechError.cancelled }
                    let text = try await recognize(
                        url: chunk.url,
                        locale: locale,
                        job: job,
                        onPartial: { partial in
                            let merged = combined.isEmpty ? partial : combined + " " + partial
                            onPartial(merged.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    )
                    let piece = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !piece.isEmpty {
                        combined = combined.isEmpty ? piece : combined + " " + piece
                    }
                    onPartial(combined)
                    if chunk.temporary {
                        try? FileManager.default.removeItem(at: chunk.url)
                    }
                }

                if job.isCancelled { throw SpeechError.cancelled }
                let final = combined.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !final.isEmpty else { throw SpeechError.empty }
                onFinish(.success(final))
            } catch {
                onFinish(.failure(error))
            }
        }
        return job
    }

    // MARK: - Chunking

    private static func makeChunks(for url: URL) throws -> [(url: URL, temporary: Bool)] {
        let duration = WaveformAnalyzer.duration(of: url)
        guard duration > 0 else { throw SpeechError.empty }
        if duration <= chunkSeconds + 2 {
            return [(url, false)]
        }
        var chunks: [(url: URL, temporary: Bool)] = []
        var start: TimeInterval = 0
        while start < duration {
            if Task.isCancelled { break }
            let end = min(duration, start + chunkSeconds)
            let piece = try AudioEditor.trim(url: url, start: start, end: end)
            chunks.append((url: piece, temporary: true))
            start = end
        }
        guard !chunks.isEmpty else { throw SpeechError.empty }
        return chunks
    }

    // MARK: - Recognition

    private static func recognize(
        url: URL,
        locale: String,
        job: TranscriptionJob,
        onPartial: @escaping (String) -> Void
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
                  recognizer.isAvailable
            else {
                continuation.resume(throwing: SpeechError.unavailable)
                return
            }

            let request = SFSpeechURLRecognitionRequest(url: url)
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            request.addsPunctuation = true
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }

            let gate = ResumeGate()
            job.addCancelHandler {
                gate.resume(continuation, with: .failure(SpeechError.cancelled))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + chunkTimeout) {
                gate.resume(continuation, with: .failure(SpeechError.unavailable))
            }

            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result {
                    let text = result.bestTranscription.formattedString
                    onPartial(text)
                    if result.isFinal {
                        gate.resume(continuation, with: .success(text))
                    }
                } else if let error {
                    gate.resume(continuation, with: .failure(error))
                }
            }
            job.register(task)
        }
    }
}

/// Ensures a continuation is resumed exactly once, whatever fires first.
private final class ResumeGate {
    private let lock = NSLock()
    private var done = false

    func resume(_ continuation: CheckedContinuation<String, Error>, with result: Result<String, Error>) {
        lock.lock()
        if done {
            lock.unlock()
            return
        }
        done = true
        lock.unlock()
        switch result {
        case .success(let value):
            continuation.resume(returning: value)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }
}
