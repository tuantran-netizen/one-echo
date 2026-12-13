import AVFoundation
import Combine
import Foundation
import Speech

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var folders: [Folder] = []
    @Published var banner: String?

    private var saveTask: Task<Void, Never>?
    private var speechTasks: [UUID: SFSpeechRecognitionTask] = [:]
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
            record.summary = Summarizer.summary(transcript, duration: duration)
            record.transcriptionState = .done
        }
        recordings.insert(record, at: 0)
        scheduleSave()
        refreshPeaks(for: record.id)
        if transcript.isEmpty, UserDefaults.standard.object(forKey: Prefs.autoTranscribe) as? Bool ?? true {
            transcribe(id: record.id)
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

    func transcribe(id: UUID, force: Bool = false, language: String? = nil) {
        guard var record = recording(with: id) else { return }
        if record.transcriptionState == .running { return }
        if !force && record.hasTranscript { return }
        guard FileManager.default.fileExists(atPath: record.fileURL.path) else { return }

        let lang = language ?? preferredLanguage
        record.transcriptionState = .running
        record.language = lang
        update(record, save: false)
        scheduleSave()

        let task = Transcriber.transcribe(
            url: record.fileURL,
            locale: lang,
            onPartial: { [weak self] partial in
                Task { @MainActor in
                    guard let self, var current = self.recording(with: id) else { return }
                    current.transcript = partial
                    self.update(current, save: false)
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor in
                    guard let self, var current = self.recording(with: id) else { return }
                    switch result {
                    case .success(let text):
                        current.transcript = text
                        current.summary = Summarizer.summary(text, duration: current.duration)
                        current.transcriptionState = .done
                    case .failure:
                        current.transcriptionState = current.hasTranscript ? .done : .failed
                        if !current.hasTranscript {
                            self.banner = "Chưa chuyển được văn bản. Kiểm tra quyền Nhận dạng giọng nói trong Cài đặt."
                        }
                    }
                    self.update(current)
                    self.speechTasks[id] = nil
                }
            }
        )
        speechTasks[id] = task
    }

    func regenerateSummary(id: UUID) {
        guard var record = recording(with: id) else { return }
        guard record.hasTranscript else { return }
        record.summary = Summarizer.summary(record.transcript, duration: record.duration)
        update(record)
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
