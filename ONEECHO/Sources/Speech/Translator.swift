import Foundation

#if canImport(Translation)
import Translation
#endif

/// One paragraph of translated text, tagged with the speaker of the paragraph
/// it came from so the reader keeps the turns of the original.
struct TranslationLine: Codable, Hashable, Identifiable {
    var id: Int
    var speaker: Int
    var text: String
}

/// Everything that talks to the translation framework. Apple's on-device
/// translation is iOS 18 and later, so the session calls are all gated; the
/// plain text helpers above them are not, because the stored translation still
/// has to decode on an iOS 16 device.
/// What the user can ask for. This is not `SpeechLanguage.supported` —
/// recognising a language and translating into it are different lists.
struct TranslationTarget: Identifiable, Hashable {
    let code: String
    let name: String

    var id: String { code }
}

enum Translator {
    static let targets: [TranslationTarget] = [
        TranslationTarget(code: "en", name: "Tiếng Anh"),
        TranslationTarget(code: "vi", name: "Tiếng Việt"),
        TranslationTarget(code: "ja", name: "Tiếng Nhật"),
        TranslationTarget(code: "ko", name: "Tiếng Hàn"),
        TranslationTarget(code: "zh-Hans", name: "Tiếng Trung (giản thể)"),
        TranslationTarget(code: "fr", name: "Tiếng Pháp"),
        TranslationTarget(code: "de", name: "Tiếng Đức"),
        TranslationTarget(code: "es", name: "Tiếng Tây Ban Nha"),
        TranslationTarget(code: "th", name: "Tiếng Thái"),
        TranslationTarget(code: "id", name: "Tiếng Indonesia"),
        TranslationTarget(code: "pt-BR", name: "Tiếng Bồ Đào Nha"),
        TranslationTarget(code: "ru", name: "Tiếng Nga")
    ]

    static var isAvailable: Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }

    static func name(for code: String) -> String {
        targets.first { $0.code == code }?.name ?? code
    }

    /// "vi-VN" is what the recognisers store; the translator wants "vi".
    static func base(_ code: String) -> String {
        let raw = code.split(separator: "-").first.map(String.init) ?? code
        return raw.isEmpty ? "en" : raw.lowercased()
    }

    /// The same paragraph split the transcript tab renders, so line N of the
    /// translation lines up with line N of the original.
    static func lines(for recording: Recording) -> [TranslationLine] {
        let source = recording.segments.isEmpty
            ? TranscriptFormatter.segments(fromFlatText: recording.transcript)
            : recording.segments
        return TranscriptFormatter.turns(from: source).enumerated().map { index, turn in
            TranslationLine(id: index, speaker: turn.speaker, text: turn.text)
        }
    }

    /// Everything the recogniser has finished saying. The half-formed last
    /// sentence is held back until it closes, so a live translation does not
    /// rewrite itself mid-word.
    static func completedText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let sentences = TranscriptFormatter.sentences(trimmed)
        guard let last = sentences.last else { return "" }
        let closed = last.hasSuffix(".") || last.hasSuffix("!") || last.hasSuffix("?") || last.hasSuffix("…")
        let done = closed ? sentences : sentences.dropLast()
        return done.joined(separator: " ")
    }

    /// Only the tail of a running transcript is worth re-translating — the whole
    /// of it would make every request slower than the last, and a live caption
    /// that lags is worse than one that only shows the last few sentences.
    static func liveSource(_ text: String, sentences limit: Int = 4) -> String {
        let completed = completedText(text)
        guard !completed.isEmpty else { return "" }
        return TranscriptFormatter.sentences(completed).suffix(limit).joined(separator: " ")
    }

    // MARK: - Framework

    #if canImport(Translation)

    @available(iOS 18.0, *)
    static func configuration(source: String?, target: String) -> TranslationSession.Configuration {
        TranslationSession.Configuration(
            source: source.map { Locale.Language(identifier: base($0)) },
            target: Locale.Language(identifier: base(target))
        )
    }

    /// Translates paragraph by paragraph and keeps the order of the input, so a
    /// failed or missing line leaves that one paragraph in its original language
    /// instead of shifting every line after it.
    @available(iOS 18.0, *)
    static func translate(_ lines: [TranslationLine], using session: TranslationSession) async throws -> [TranslationLine] {
        guard !lines.isEmpty else { return [] }

        let requests = lines.map {
            TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id))
        }
        let responses = try await session.translations(from: requests)

        var byID: [Int: String] = [:]
        for response in responses {
            guard let raw = response.clientIdentifier, let id = Int(raw) else { continue }
            let text = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { byID[id] = text }
        }

        return lines.map { line in
            var copy = line
            if let text = byID[line.id] { copy.text = text }
            return copy
        }
    }

    /// One paragraph is enough for a live caption, and asking for one keeps the
    /// round trip short enough to feel live.
    @available(iOS 18.0, *)
    static func translate(_ text: String, using session: TranslationSession, identifier: String = "live") async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let request = TranslationSession.Request(sourceText: trimmed, clientIdentifier: identifier)
        let responses = try await session.translations(from: [request])
        return responses.first?.targetText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    #endif
}
