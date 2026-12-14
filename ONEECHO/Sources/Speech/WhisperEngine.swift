import AVFoundation
import Foundation
import SpeakerKit
import WhisperKit

/// On-device Whisper through Core ML. Apple's recogniser is tuned for clean,
/// close-talked dictation; it falls apart on music, reverberation and distance.
/// Whisper accepts far more acoustic disorder, so it is the engine that runs
/// first here and Apple's stays as the fallback when no model is on disk.
enum WhisperModelSize: String, CaseIterable, Identifiable {
    case small
    case large

    var id: String { rawValue }

    /// Folder name inside argmaxinc/whisperkit-coreml.
    var variant: String {
        switch self {
        case .small: return "small"
        case .large: return "large-v3-v20240930_626MB"
        }
    }

    var title: String {
        switch self {
        case .small: return "Tiêu chuẩn"
        case .large: return "Chính xác nhất"
        }
    }

    var fileName: String {
        switch self {
        case .small: return "Whisper small"
        case .large: return "Whisper large-v3"
        }
    }

    /// Sizes are the sum of every file in the published Core ML folder.
    var detail: String {
        switch self {
        case .small: return "486 MB · nhanh, đủ tốt cho hội thoại rõ"
        case .large: return "627 MB · tốt nhất cho audio khó, có nhạc hoặc ồn"
        }
    }

    var engineLabel: String {
        switch self {
        case .small: return "Whisper small"
        case .large: return "Whisper large-v3"
        }
    }

    /// Quality is the whole point of the neural engine, and the two quantised
    /// folders are 486 MB and 627 MB — a hundred and forty megabytes is not
    /// worth losing the model that survives music and room noise.
    static var selected: WhisperModelSize {
        WhisperModelSize(rawValue: UserDefaults.standard.string(forKey: Prefs.whisperModel) ?? "") ?? .large
    }
}

struct WhisperOutcome: Sendable {
    var segments: [TranscriptSegment]
    var speakerCount: Int
    /// Whisper's own language code, e.g. "vi" or "en".
    var language: String
    var engine: String
}

struct WhisperFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// Serialises every model touch: Core ML models must not be loaded twice and
/// the audio array handed to the diariser is large enough to matter.
actor WhisperEngine {
    static let shared = WhisperEngine()

    private var pipe: WhisperKit?
    private var pipeFolder: String?
    private var speakerKit: SpeakerKit?

    private static let fileManager = FileManager.default

    nonisolated static var modelsDirectory: URL {
        let url = LibraryPaths.documents.appendingPathComponent("Models", isDirectory: true)
        if !fileManager.fileExists(atPath: url.path) {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    // MARK: - Model bookkeeping

    nonisolated static func storedFolder(for variant: String) -> URL? {
        guard let relative = UserDefaults.standard.string(forKey: pointerKey(variant)),
              !relative.isEmpty else { return nil }
        let url = modelsDirectory.appendingPathComponent(relative)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    nonisolated static func isDownloaded(_ size: WhisperModelSize) -> Bool {
        storedFolder(for: size.variant) != nil
    }

    nonisolated static func isAnyModelDownloaded() -> Bool {
        WhisperModelSize.allCases.contains { isDownloaded($0) }
    }

    /// The downloader returns an absolute path inside the app container, and
    /// that container changes on reinstall. Store the part below `Models` so a
    /// moved container still resolves.
    nonisolated private static func remember(folder: URL, for variant: String) {
        let base = modelsDirectory.standardizedFileURL.path
        let path = folder.standardizedFileURL.path
        var relative = path
        if path.hasPrefix(base) {
            relative = String(path.dropFirst(base.count))
            while relative.hasPrefix("/") { relative.removeFirst() }
        }
        UserDefaults.standard.set(relative, forKey: pointerKey(variant))
    }

    nonisolated private static func pointerKey(_ variant: String) -> String {
        "whisperFolder.\(variant)"
    }

    /// Clearing the whole tree is the only way to give the space back: the Hub
    /// keeps the blobs beside the snapshot and a folder delete would orphan them.
    nonisolated static func deleteAllModels() {
        try? fileManager.removeItem(at: modelsDirectory)
        for size in WhisperModelSize.allCases {
            UserDefaults.standard.removeObject(forKey: pointerKey(size.variant))
        }
    }

    // MARK: - Public surface

    func prepare(_ size: WhisperModelSize, onProgress: @escaping @Sendable (Double, String) -> Void) async throws {
        _ = try await modelFolder(size, onProgress: onProgress)
    }

    func releaseModels() async {
        if let pipe { await pipe.unloadModels() }
        pipe = nil
        pipeFolder = nil
        if let speakerKit { await speakerKit.unloadModels() }
        speakerKit = nil
    }

    func transcribe(
        url: URL,
        languageCode: String?,
        model: WhisperModelSize,
        labelSpeakers: Bool,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> WhisperOutcome {
        onProgress(0.02, "Đang chuẩn bị mô hình…")
        let folder = try await modelFolder(model, onProgress: onProgress)
        let kit = try await pipeline(folder: folder)

        var options = DecodingOptions()
        options.task = .transcribe
        options.language = languageCode.map(Self.whisperCode)
        options.usePrefillPrompt = true
        options.detectLanguage = languageCode == nil
        options.skipSpecialTokens = true
        options.wordTimestamps = labelSpeakers
        options.temperature = 0
        options.temperatureFallbackCount = 3
        // `.vad` was measured truncating: on a 119 s file it stopped at 28.7 s
        // and returned 49 words where no chunking returned 239. Whisper already
        // windows at 30 s, so its own chunking is the safer default here.
        // Spelled out because the property is optional and a bare `.none` would
        // bind to `Optional.none`, which leaves the strategy unset.
        options.chunkingStrategy = ChunkingStrategy.none

        onProgress(0.10, "Đang nghe bản ghi…")

        // Full-file loading costs 115 MB per half hour of 16 kHz mono; above ten
        // minutes the incremental reader keeps that flat instead.
        let seconds = Self.duration(of: url)
        let input = AudioInputOptions(
            audioLoadingMode: seconds > 600 ? .incremental : .fullFile
        )
        let results = try await kit.transcribe(audioPath: url.path, audioInputOptions: input, decodeOptions: options)

        var segments: [TranscriptSegment] = []
        for result in results {
            for segment in result.segments {
                let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                segments.append(TranscriptSegment(
                    start: Double(segment.start),
                    end: Double(segment.end),
                    text: text
                ))
            }
        }
        guard !segments.isEmpty else { throw SpeechError.empty }

        let language = results.first?.language ?? "vi"
        var speakerCount = 0

        if labelSpeakers {
            onProgress(0.72, "Đang tách người nói…")
            if let labelled = try? await runSpeakerLabels(results: results, url: url), labelled.count > 1 {
                segments = labelled.segments
                speakerCount = labelled.count
            }
            // A throw here is not fatal: the caller still has the transcript and
            // falls back to the cheap acoustic splitter.
        }

        onProgress(1, "Xong")
        return WhisperOutcome(
            segments: segments,
            speakerCount: speakerCount,
            language: language,
            engine: model.engineLabel
        )
    }

    // MARK: - Pipeline

    private func pipeline(folder: URL) async throws -> WhisperKit {
        if let pipe, pipeFolder == folder.path { return pipe }
        if let pipe { await pipe.unloadModels() }
        pipe = nil

        let config = WhisperKitConfig(
            modelFolder: folder.path,
            verbose: false,
            prewarm: false,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        pipe = kit
        pipeFolder = folder.path
        return kit
    }

    private func modelFolder(
        _ size: WhisperModelSize,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> URL {
        if let existing = Self.storedFolder(for: size.variant) { return existing }

        onProgress(0.03, "Đang tải \(size.fileName)…")
        do {
            let folder = try await WhisperKit.download(
                variant: size.variant,
                downloadBase: Self.modelsDirectory,
                progressCallback: { progress in
                    let fraction = 0.03 + progress.fractionCompleted * 0.9
                    onProgress(fraction, "Đang tải \(size.fileName)… \(Int(progress.fractionCompleted * 100))%")
                }
            )
            Self.remember(folder: folder, for: size.variant)
            return folder
        } catch {
            throw WhisperFailure(
                message: "Không tải được mô hình. Kiểm tra mạng rồi thử lại trong Cài đặt."
            )
        }
    }

    private func speakerPipeline() async throws -> SpeakerKit {
        if let speakerKit { return speakerKit }
        let config = PyannoteConfig(downloadBase: Self.modelsDirectory.path, verbose: false)
        let kit = try await SpeakerKit(config)
        speakerKit = kit
        return kit
    }

    private func runSpeakerLabels(
        results: [TranscriptionResult],
        url: URL
    ) async throws -> (segments: [TranscriptSegment], count: Int) {
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: url.path)
        guard samples.count >= WhisperKit.sampleRate else { throw SpeechError.empty }

        let kit = try await speakerPipeline()
        let diarised = try await kit.diarize(audioArray: samples)
        let grouped = diarised.addSpeakerInfo(to: results, strategy: .subsegment)

        var output: [TranscriptSegment] = []
        for group in grouped {
            for part in group {
                let raw = part.text.isEmpty ? (part.transcription?.text ?? "") : part.text
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let speaker = (part.speaker.speakerId ?? 0) + 1
                output.append(TranscriptSegment(
                    start: Double(part.startTime),
                    end: Double(part.endTime),
                    text: text,
                    speaker: speaker
                ))
            }
        }
        guard !output.isEmpty else { throw SpeechError.empty }
        let count = Set(output.map { $0.speaker }).filter { $0 > 0 }.count
        return (output, count)
    }

    // MARK: - Helpers

    /// "vi-VN" is a BCP-47 tag; Whisper wants the bare language subtag.
    nonisolated static func whisperCode(_ code: String) -> String {
        let base = code.split(separator: "-").first.map(String.init) ?? code
        return base.lowercased()
    }

    nonisolated private static func duration(of url: URL) -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0 else { return 0 }
        return Double(file.length) / file.fileFormat.sampleRate
    }
}

/// Keeps model download state out of the storage layer so Settings can render
/// progress without polling the engine.
@MainActor
final class WhisperModels: ObservableObject {
    static let shared = WhisperModels()

    @Published private(set) var downloaded: Set<String> = []
    @Published private(set) var progress: Double?
    @Published private(set) var message: String?
    @Published private(set) var selection: WhisperModelSize

    init() {
        selection = WhisperModelSize.selected
        refresh()
    }

    func refresh() {
        downloaded = Set(WhisperModelSize.allCases.filter { WhisperEngine.isDownloaded($0) }.map { $0.variant })
    }

    func isReady(_ size: WhisperModelSize) -> Bool {
        downloaded.contains(size.variant)
    }

    var isBusy: Bool { progress != nil }

    func choose(_ size: WhisperModelSize) {
        selection = size
        UserDefaults.standard.set(size.rawValue, forKey: Prefs.whisperModel)
    }

    func download(_ size: WhisperModelSize) {
        guard progress == nil else { return }
        choose(size)
        progress = 0.01
        message = "Đang kết nối…"

        let relay: @Sendable (Double, String) -> Void = { [weak self] fraction, label in
            Task { @MainActor in
                self?.progress = fraction
                self?.message = label
            }
        }
        let box = ProgressRelay(relay)

        Task {
            do {
                try await WhisperEngine.shared.prepare(size) { fraction, label in
                    box.send(fraction, label)
                }
                self.progress = nil
                self.message = "Đã tải \(size.fileName)."
                self.refresh()
                Haptics.success()
            } catch {
                self.progress = nil
                self.message = (error as? LocalizedError)?.errorDescription ?? "Tải mô hình thất bại."
                self.refresh()
            }
        }
    }

    func removeAll() {
        WhisperEngine.deleteAllModels()
        message = "Đã xoá mô hình khỏi máy."
        refresh()
    }

    func clearMessage() {
        message = nil
    }
}

/// Carries a closure across the actor boundary without making the caller
/// Sendable — the handler only ever hops to the main actor itself.
struct ProgressRelay: @unchecked Sendable {
    private let handler: (Double, String) -> Void

    init(_ handler: @escaping (Double, String) -> Void) {
        self.handler = handler
    }

    func send(_ fraction: Double, _ label: String) {
        handler(fraction, label)
    }
}
