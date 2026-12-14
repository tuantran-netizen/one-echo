import AVFoundation
import Combine
import Foundation

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var folders: [Folder] = []
    @Published var banner: String?
    @Published private(set) var transcribeProgress: [UUID: (fraction: Double, label: String)] = [:]

    private var saveTask: Task<Void, Never>?
    private var speechTasks: [UUID: TranscriptionJob] = [:]
    private var didLoad = false

    private struct Payload: Codable {
        var recordings: [Recording]
        var folders: [Folder]
    }

    init() {
        LibraryPaths.prepare()
        load()
    }

    // MARK: - Persistence

    func load() {
        LibraryPaths.prepare()
        guard let data = try? Data(contentsOf: LibraryPaths.indexURL) else {
            didLoad = true
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(Payload.self, from: data) else {
            didLoad = true
            return
        }
        recordings = payload.recordings.sorted { $0.createdAt > $1.createdAt }
        folders = payload.folders
        pruneMissingFiles()
        didLoad = true
    }

    /// Files can vanish when the app folder is edited in the Files app.
    private func pruneMissingFiles() {
        let fm = FileManager.default
        recordings.removeAll { record in
            !record.fileName.isEmpty && !fm.fileExists(atPath: record.fileURL.path)
        }
    }

    func saveNow() {
        saveTask?.cancel()
        guard didLoad else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(Payload(recordings: recordings, folders: folders)) else { return }
        try? data.write(to: LibraryPaths.indexURL, options: .atomic)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    // MARK: - Queries

    func recording(with id: UUID) -> Recording? {
        recordings.first { $0.id == id }
    }

    func folder(with id: UUID?) -> Folder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    func folderName(for id: UUID?) -> String? {
        folder(with: id)?.name
    }

    func count(in folderID: UUID) -> Int {
        recordings.filter { $0.folderID == folderID }.count
    }

    var totalDuration: TimeInterval {
        recordings.reduce(0) { $0 + $1.duration }
    }

    func storageBytes() -> Int64 {
        recordings.reduce(0) { $0 + max($1.fileSize, 0) }
    }

    func suggestedTitle() -> String {
        let base = "Bản ghi"
        var index = recordings.count + 1
        let existing = Set(recordings.map { $0.title })
        while existing.contains("\(base) \(index)") { index += 1 }
        return "\(base) \(index)"
    }

    func filtered(query: String, filter: LibraryFilter, sort: SortOption) -> [Recording] {
        var items = recordings

        switch filter {
        case .all:
            break
        case .favorites:
            items = items.filter { $0.isFavorite }
        case .folder(let id):
            items = items.filter { $0.folderID == id }
        }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            items = items.filter {
                $0.title.lowercased().contains(needle) || $0.transcript.lowercased().contains(needle)
            }
        }

        switch sort {
        case .newest:
            items.sort { $0.createdAt > $1.createdAt }
        case .oldest:
            items.sort { $0.createdAt < $1.createdAt }
        case .longest:
            items.sort { $0.duration > $1.duration }
        case .title:
            items.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return items
    }

    /// Sections by day, in the order the filtered list already has.
    func sections(for items: [Recording], sort: SortOption) -> [(title: String, items: [Recording])] {
        guard sort == .newest || sort == .oldest else {
            return [(title: sort.title, items: items)]
        }
        var order: [String] = []
        var buckets: [String: [Recording]] = [:]
        for item in items {
            let key = Fmt.dayHeader(item.createdAt)
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key]?.append(item)
        }
        return order.map { (title: $0, items: buckets[$0] ?? []) }
    }

    // MARK: - Mutations

    func update(_ recording: Recording, save: Bool = true) {
        guard let index = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[index] = recording
        if save { scheduleSave() }
    }

    func delete(_ recording: Recording) {
        speechTasks[recording.id]?.cancel()
        speechTasks[recording.id] = nil
        transcribeProgress[recording.id] = nil
        try? FileManager.default.removeItem(at: recording.fileURL)
        recordings.removeAll { $0.id == recording.id }
        saveNow()
    }

    func deleteAll() {
        for record in recordings {
            try? FileManager.default.removeItem(at: record.fileURL)
        }
        speechTasks.values.forEach { $0.cancel() }
        speechTasks.removeAll()
        recordings.removeAll()
        saveNow()
    }

    func toggleFavorite(_ recording: Recording) {
        guard var record = self.recording(with: recording.id) else { return }
        record.isFavorite.toggle()
        update(record)
    }

    func rename(_ recording: Recording, to title: String) {
        guard var record = self.recording(with: recording.id) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        record.title = trimmed.isEmpty ? record.title : trimmed
        update(record)
    }

    func move(_ recording: Recording, to folderID: UUID?) {
        guard var record = self.recording(with: recording.id) else { return }
        record.folderID = folderID
        update(record)
    }

    @discardableResult
    func duplicate(_ recording: Recording) -> Recording? {
        let fm = FileManager.default
        let name = "copy-\(UUID().uuidString).\(recording.fileURL.pathExtension)"
        let destination = LibraryPaths.audioDirectory.appendingPathComponent(name)
        do {
            try fm.copyItem(at: recording.fileURL, to: destination)
        } catch {
            banner = "Không sao chép được tệp."
            return nil
        }
        var copy = recording
        copy.id = UUID()
        copy.fileName = name
        copy.title = "\(recording.title) · bản sao"
        copy.createdAt = Date()
        copy.isFavorite = false
        recordings.insert(copy, at: 0)
        saveNow()
        return copy
    }

    /// Adds a finished audio file (recording result, trim, enhance) as a new item.
    @discardableResult
    func addFile(at url: URL, title: String, duration: TimeInterval, peaks: [Float] = [], transcript: String = "") -> Recording {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        var record = Recording(
            title: title,
            fileName: url.lastPathComponent,
            duration: duration,
            transcript: transcript,
            peaks: peaks,
            language: preferredLanguage,
            fileSize: size
        )
        record.transcriptionState = transcript.isEmpty ? .idle : .done
        if !transcript.isEmpty {
            record.segments = TranscriptFormatter.segments(fromFlatText: transcript)
            // A copied transcript may already carry "Người nói N:" labels.
            record.speakerCount = Set(record.segments.map { $0.speaker }).filter { $0 > 0 }.count
            record.summary = Summarizer.summary(transcript, duration: duration)
            record.summaryEngine = SummaryEngine.extractive.rawValue
            record.transcriptionState = .done
        }
        recordings.insert(record, at: 0)
        scheduleSave()
        refreshPeaks(for: record.id)
        if transcript.isEmpty, UserDefaults.standard.object(forKey: Prefs.autoTranscribe) as? Bool ?? true {
            transcribe(id: record.id)
        } else if !transcript.isEmpty {
            // Upgrade the quick extractive summary to an AI one when possible.
            buildSummary(for: record.id, transcript: transcript)
        }
        return record
    }

    func refreshPeaks(for id: UUID) {
        guard let record = recording(with: id) else { return }
        let url = record.fileURL
        Task.detached(priority: .utility) {
            let peaks = WaveformAnalyzer.peaks(from: url, count: 128)
            guard !peaks.isEmpty else { return }
            await MainActor.run {
                guard var current = self.recording(with: id), current.peaks.count < 64 else { return }
                current.peaks = peaks
                self.update(current)
            }
        }
    }

    // MARK: - Import

    func importAudio(from url: URL) async -> Recording? {
        let fm = FileManager.default
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let destination = LibraryPaths.uniqueAudioURL(extension: ext)
        do {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            try fm.copyItem(at: url, to: destination)
        } catch {
            banner = "Không nhập được tệp này."
            return nil
        }

        let asset = AVURLAsset(url: destination)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let title = url.deletingPathExtension().lastPathComponent
        return addFile(at: destination, title: title, duration: duration)
    }

    // MARK: - Folders

    @discardableResult
    func createFolder(name: String) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let folder = Folder(name: trimmed)
        folders.append(folder)
        saveNow()
        return folder
    }

    func renameFolder(_ folder: Folder, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].name = trimmed
        saveNow()
    }

    func deleteFolder(_ folder: Folder) {
        for index in recordings.indices where recordings[index].folderID == folder.id {
            recordings[index].folderID = nil
        }
        folders.removeAll { $0.id == folder.id }
        saveNow()
    }

    // MARK: - Speech

    var preferredLanguage: String {
        UserDefaults.standard.string(forKey: Prefs.speechLanguage) ?? SpeechLanguage.deviceDefault()
    }

    func transcribe(id: UUID, force: Bool = false, language: String? = nil, separateSpeakers: Bool? = nil) {
        guard var record = recording(with: id) else { return }
        if record.transcriptionState == .running { return }
        if !force && record.hasTranscript { return }
        guard FileManager.default.fileExists(atPath: record.fileURL.path) else {
            banner = "Tệp âm thanh không còn trên máy."
            return
        }

        let lang = language ?? preferredLanguage
        let diarize = separateSpeakers
            ?? (UserDefaults.standard.object(forKey: Prefs.separateSpeakers) as? Bool ?? true)

        let neuralWanted = UserDefaults.standard.object(forKey: Prefs.neuralEngine) as? Bool ?? true
        let model = WhisperModelSize.selected
        let neuralReady = WhisperEngine.isDownloaded(model)
        let useNeural = neuralWanted && neuralReady
        let autoDetect = UserDefaults.standard.object(forKey: Prefs.autoDetectLanguage) as? Bool ?? true

        if neuralWanted, !neuralReady {
            banner = "Chưa tải mô hình \(model.fileName). Vào Cài đặt → Nhận dạng AI để tải."
        }

        record.transcriptionState = .running
        record.language = lang
        record.segments = []
        record.speakerCount = 0
        update(record, save: false)
        scheduleSave()
        transcribeProgress[id] = (0.01, "Đang chuẩn bị…")

        let task = Transcriber.transcribe(
            url: record.fileURL,
            locale: lang,
            separateSpeakers: diarize,
            useNeural: useNeural,
            neuralModel: model,
            autoDetectLanguage: autoDetect,
            onPartial: { [weak self] partial in
                Task { @MainActor in
                    guard let self, var current = self.recording(with: id) else { return }
                    current.transcript = partial
                    self.update(current, save: false)
                }
            },
            onProgress: { [weak self] fraction, label in
                Task { @MainActor in
                    self?.transcribeProgress[id] = (fraction, label)
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor in
                    guard let self, var current = self.recording(with: id) else { return }
                    self.transcribeProgress[id] = nil

                    switch result {
                    case .success(let output):
                        current.transcript = output.text
                        current.segments = output.segments
                        current.speakerCount = output.speakerCount
                        current.transcriptionEngine = output.engine
                        current.language = output.language
                        current.transcriptionState = .done
                        self.update(current)
                        if output.failedChunks > 0 {
                            self.banner = "Đã chuyển văn bản, nhưng \(output.failedChunks) đoạn không nhận dạng được nên còn thiếu."
                        }
                        self.buildSummary(for: id, transcript: output.text, language: output.language)
                        // The model costs hundreds of megabytes of RAM while
                        // loaded, so it goes away once the queue is empty.
                        if self.speechTasks.count <= 1 {
                            await WhisperEngine.shared.releaseModels()
                        }

                    case .failure(let error):
                        // Partial text is kept, but the recording is never marked
                        // done on a failure — that was the silent truncation.
                        if current.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            current.transcriptionState = .failed
                            self.update(current)
                            self.banner = (error as? LocalizedError)?.errorDescription
                                ?? "Chưa chuyển được văn bản."
                        } else {
                            current.transcriptionState = .failed
                            self.update(current)
                            self.banner = "Chỉ chuyển được một phần bản ghi. Chạm Tạo lại để chạy tiếp."
                        }
                    }
                    self.speechTasks[id] = nil
                }
            }
        )
        speechTasks[id] = task
    }

    /// Runs the summariser (Apple Intelligence when the device has it) and
    /// stores which engine produced the text so the UI can say so.
    func buildSummary(for id: UUID, transcript: String, language: String? = nil) {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let record = recording(with: id) else { return }
        let duration = record.duration
        let localeCode = language ?? record.language

        Task { @MainActor in
            let output = await SummaryGenerator.summarize(
                transcript: text,
                duration: duration,
                localeCode: localeCode
            )
            guard var current = self.recording(with: id) else { return }
            guard current.transcript == transcript else { return }
            current.summary = output.text
            current.summaryEngine = output.engine
            self.update(current)
        }
    }

    func regenerateSummary(id: UUID) {
        guard let record = recording(with: id) else { return }
        guard record.hasTranscript else { return }
        buildSummary(for: id, transcript: record.transcript, language: record.language)
    }

    /// Re-labels speakers on an existing transcript without redoing recognition
    /// when the segments still carry timing. A transcript that was typed or
    /// edited has no timing left, so that case listens to the file again.
    func separateSpeakers(id: UUID) {
        guard let record = recording(with: id) else { return }
        guard record.hasTranscript, record.transcriptionState != .running else { return }
        guard FileManager.default.fileExists(atPath: record.fileURL.path) else {
            banner = "Tệp âm thanh không còn trên máy."
            return
        }

        let timed = record.segments.contains { $0.end > $0.start }
        if !timed {
            transcribe(id: id, force: true, separateSpeakers: true)
            return
        }

        let segments = record.segments
        let url = record.fileURL
        transcribeProgress[id] = (0.5, "Đang tách người nói…")

        Task.detached(priority: .userInitiated) {
            let outcome = Diarizer.separate(segments: segments, audio: url)
            await MainActor.run {
                guard var current = self.recording(with: id) else { return }
                self.transcribeProgress[id] = nil
                current.segments = outcome.segments
                current.speakerCount = outcome.speakerCount
                current.transcript = TranscriptFormatter.plainText(from: outcome.segments)
                if outcome.speakerCount > 1 {
                    self.banner = "Đã tách \(outcome.speakerCount) người nói."
                } else {
                    self.banner = "Không tách được người nói — âm thanh có vẻ chỉ một giọng."
                }
                self.update(current)
            }
        }
    }

    /// Stores a finished translation. The source and target travel with it so
    /// the tab can say what it is looking at even after a relaunch.
    func setTranslation(_ lines: [TranslationLine], source: String, target: String, for id: UUID) {
        guard var record = recording(with: id) else { return }
        record.translation = lines
        record.translationSource = source
        record.translationTarget = target
        update(record)
    }

    func clearTranslation(for id: UUID) {
        guard var record = recording(with: id) else { return }
        record.translation = []
        record.translationSource = ""
        record.translationTarget = ""
        update(record)
    }

    /// What the live pane translates into during a recording.
    var liveTranslationTarget: String {
        UserDefaults.standard.string(forKey: Prefs.liveTranslationTarget) ?? "en"
    }

    func dismissBanner() {
        banner = nil
    }
}

enum SpeechLanguage {
    static let supported: [(code: String, name: String)] = [
        ("vi-VN", "Tiếng Việt"),
        ("en-US", "English (US)"),
        ("en-GB", "English (UK)"),
        ("ja-JP", "日本語"),
        ("ko-KR", "한국어"),
        ("zh-CN", "中文 (简体)"),
        ("fr-FR", "Français"),
        ("de-DE", "Deutsch"),
        ("es-ES", "Español"),
        ("th-TH", "ไทย"),
        ("id-ID", "Bahasa Indonesia"),
        ("pt-BR", "Português (BR)"),
        ("ru-RU", "Русский")
    ]

    static func name(for code: String) -> String {
        supported.first { $0.code == code }?.name ?? code
    }

    /// Maps a bare recogniser subtag ("vi", "en", "zh") back onto the code the
    /// rest of the app stores and displays.
    static func code(matching raw: String, fallback: String) -> String {
        let needle = raw.lowercased()
        guard !needle.isEmpty else { return fallback }
        if let exact = supported.first(where: { $0.code.lowercased() == needle }) { return exact.code }
        if let prefixed = supported.first(where: { $0.code.lowercased().hasPrefix(needle + "-") }) {
            return prefixed.code
        }
        return fallback
    }

    static func deviceDefault() -> String {
        let code = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        if supported.contains(where: { $0.code == code }) { return code }
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        if let match = supported.first(where: { $0.code.hasPrefix(language + "-") }) {
            return match.code
        }
        return supported.contains(where: { $0.code == "\(language)-\(language.uppercased())" })
            ? "\(language)-\(language.uppercased())"
            : "en-US"
    }
}
