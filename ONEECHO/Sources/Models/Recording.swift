import Foundation

enum LibraryPaths {
    static let documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let audioDirectory: URL = documents.appendingPathComponent("Recordings", isDirectory: true)
    static let exportsDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
    static let indexURL: URL = documents.appendingPathComponent("library.json")

    static func prepare() {
        createIfNeeded(audioDirectory)
        createIfNeeded(exportsDirectory)
    }

    private static func createIfNeeded(_ url: URL) {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    static func uniqueAudioURL(extension ext: String = "m4a") -> URL {
        audioDirectory.appendingPathComponent("rec-\(UUID().uuidString).\(ext)")
    }

    static func uniqueExportURL(extension ext: String) -> URL {
        createIfNeeded(exportsDirectory)
        return exportsDirectory.appendingPathComponent("one-echo-\(UUID().uuidString).\(ext)")
    }
}

enum TranscriptionState: String, Codable {
    case idle, running, done, failed
}

struct Recording: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String = ""
    var fileName: String = ""
    var createdAt: Date = Date()
    var duration: TimeInterval = 0
    var folderID: UUID?
    var isFavorite: Bool = false
    var transcript: String = ""
    var summary: String = ""
    var segments: [TranscriptSegment] = []
    var speakerCount: Int = 0
    var summaryEngine: String = ""
    var transcriptionEngine: String = ""
    /// Paragraphs of the machine translation, in the same order as the
    /// transcript's paragraphs so a speaker keeps their lines.
    var translation: [TranslationLine] = []
    var translationSource: String = ""
    var translationTarget: String = ""
    var peaks: [Float] = []
    var transcriptionState: TranscriptionState = .idle
    var language: String = "vi-VN"
    var fileSize: Int64 = 0

    var fileURL: URL { LibraryPaths.audioDirectory.appendingPathComponent(fileName) }

    var hasTranscript: Bool {
        !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasSummary: Bool {
        !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasSeparatedSpeakers: Bool {
        speakerCount > 1 && segments.contains { $0.speaker > 0 }
    }

    var hasTranslation: Bool {
        !translation.isEmpty
    }

    var summaryEngineLabel: String {
        (SummaryEngine(rawValue: summaryEngine) ?? .extractive).label
    }

    var metaLine: String {
        "\(Fmt.clock(createdAt)) · \(Fmt.duration(duration))"
    }

    init(id: UUID = UUID(),
         title: String,
         fileName: String,
         createdAt: Date = Date(),
         duration: TimeInterval = 0,
         folderID: UUID? = nil,
         isFavorite: Bool = false,
         transcript: String = "",
         summary: String = "",
         segments: [TranscriptSegment] = [],
         speakerCount: Int = 0,
         summaryEngine: String = "",
         transcriptionEngine: String = "",
         translation: [TranslationLine] = [],
         translationSource: String = "",
         translationTarget: String = "",
         peaks: [Float] = [],
         transcriptionState: TranscriptionState = .idle,
         language: String = "vi-VN",
         fileSize: Int64 = 0) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.createdAt = createdAt
        self.duration = duration
        self.folderID = folderID
        self.isFavorite = isFavorite
        self.transcript = transcript
        self.summary = summary
        self.segments = segments
        self.speakerCount = speakerCount
        self.summaryEngine = summaryEngine
        self.transcriptionEngine = transcriptionEngine
        self.translation = translation
        self.translationSource = translationSource
        self.translationTarget = translationTarget
        self.peaks = peaks
        self.transcriptionState = transcriptionState
        self.language = language
        self.fileSize = fileSize
    }

    // Tolerant decoding: a missing key must not wipe the whole library.
    private enum CodingKeys: String, CodingKey {
        case id, title, fileName, createdAt, duration, folderID, isFavorite
        case transcript, summary, segments, speakerCount, summaryEngine, transcriptionEngine
        case translation, translationSource, translationTarget
        case peaks, transcriptionState, language, fileSize
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Bản ghi"
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        folderID = try c.decodeIfPresent(UUID.self, forKey: .folderID)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript) ?? ""
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        segments = try c.decodeIfPresent([TranscriptSegment].self, forKey: .segments) ?? []
        speakerCount = try c.decodeIfPresent(Int.self, forKey: .speakerCount) ?? 0
        summaryEngine = try c.decodeIfPresent(String.self, forKey: .summaryEngine) ?? ""
        transcriptionEngine = try c.decodeIfPresent(String.self, forKey: .transcriptionEngine) ?? ""
        translation = try c.decodeIfPresent([TranslationLine].self, forKey: .translation) ?? []
        translationSource = try c.decodeIfPresent(String.self, forKey: .translationSource) ?? ""
        translationTarget = try c.decodeIfPresent(String.self, forKey: .translationTarget) ?? ""
        peaks = try c.decodeIfPresent([Float].self, forKey: .peaks) ?? []
        transcriptionState = try c.decodeIfPresent(TranscriptionState.self, forKey: .transcriptionState) ?? .idle
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "vi-VN"
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
    }
}

struct Folder: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date()

    init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

enum SortOption: String, CaseIterable, Identifiable {
    case newest, oldest, longest, title

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: return "Mới nhất"
        case .oldest: return "Cũ nhất"
        case .longest: return "Dài nhất"
        case .title: return "Tên A–Z"
        }
    }
}

enum LibraryFilter: Hashable {
    case all
    case favorites
    case folder(UUID)
}
