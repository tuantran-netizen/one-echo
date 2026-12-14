import Foundation

/// One timed line of transcript. `speaker` is 0 when speakers were not
/// separated, otherwise 1...n ordered by first appearance talk time.
struct TranscriptSegment: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var start: TimeInterval
    var end: TimeInterval
    var text: String
    var speaker: Int

    init(id: UUID = UUID(), start: TimeInterval, end: TimeInterval, text: String, speaker: Int = 0) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
    }

    var duration: TimeInterval { max(0, end - start) }
}

/// A block of consecutive speech by the same speaker — what the detail view
/// renders as one paragraph.
struct TranscriptTurn: Hashable {
    var speaker: Int
    var start: TimeInterval
    var end: TimeInterval
    var text: String
}

enum TranscriptFormatter {
    private static let sentenceTerminators: Set<Character> = [".", "!", "?", "…"]
    private static let maxSentencesPerTurn = 3
    private static let maxCharactersPerTurn = 340

    static func isSeparated(_ segments: [TranscriptSegment]) -> Bool {
        segments.contains { $0.speaker > 0 }
    }

    static func speakerName(_ speaker: Int) -> String {
        speaker > 0 ? "Người nói \(speaker)" : ""
    }

    /// Groups segments into readable blocks. Without speaker labels the blocks
    /// are still cut every few sentences, so a long recording never renders as
    /// a single wall of text.
    static func turns(from segments: [TranscriptSegment]) -> [TranscriptTurn] {
        let separated = isSeparated(segments)
        var turns: [TranscriptTurn] = []
        var open: TranscriptTurn?

        for segment in segments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let speaker = separated ? segment.speaker : 0

            if var current = open, current.speaker == speaker, !needsBreak(current, adding: text) {
                current.text = join(current.text, text)
                current.end = max(current.end, segment.end)
                open = current
            } else {
                if let current = open { turns.append(current) }
                open = TranscriptTurn(speaker: speaker, start: segment.start, end: segment.end, text: text)
            }
        }

        if let current = open { turns.append(current) }
        return turns
    }

    static func plainText(from segments: [TranscriptSegment]) -> String {
        let separated = isSeparated(segments)
        return turns(from: segments)
            .map { turn -> String in
                guard separated, turn.speaker > 0 else { return turn.text }
                return "\(speakerName(turn.speaker)): \(turn.text)"
            }
            .joined(separator: "\n\n")
    }

    /// Splits a flat transcript back into segments when only the text survived,
    /// so an edited transcript still renders with paragraph breaks.
    static func segments(fromFlatText text: String) -> [TranscriptSegment] {
        let paragraphs = text
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var result: [TranscriptSegment] = []
        for paragraph in paragraphs where !paragraph.isEmpty {
            let (speaker, body) = peelSpeakerPrefix(paragraph)
            for sentence in splitSentences(body) {
                result.append(TranscriptSegment(start: 0, end: 0, text: sentence, speaker: speaker))
            }
        }
        return result
    }

    /// Sentence boundaries, exposed for the live translation pane and anything
    /// else that needs to know when a thought has finished.
    static func sentences(_ text: String) -> [String] {
        splitSentences(text)
    }

    // MARK: - Internals

    private static func peelSpeakerPrefix(_ text: String) -> (speaker: Int, body: String) {
        for index in 1...9 {
            let prefix = "Người nói \(index):"
            if text.hasPrefix(prefix) {
                let body = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                return (index, body)
            }
        }
        return (0, text)
    }

    private static func splitSentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let characters = Array(text)

        for index in characters.indices {
            let character = characters[index]
            current.append(character)
            guard sentenceTerminators.contains(character) else { continue }
            let next = characters.index(after: index)
            let atEnd = next >= characters.endIndex
            let followedBySpace = !atEnd && characters[next].isWhitespace
            // "TP.HCM" has no space after the dot, so this keeps it whole.
            guard atEnd || followedBySpace else { continue }
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 2 {
                result.append(trimmed)
                current = ""
            }
        }

        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }

    private static func needsBreak(_ turn: TranscriptTurn, adding text: String) -> Bool {
        let combined = turn.text + " " + text
        if combined.count > maxCharactersPerTurn { return true }
        return terminatorCount(combined) > maxSentencesPerTurn
    }

    private static func terminatorCount(_ text: String) -> Int {
        text.reduce(0) { $0 + (sentenceTerminators.contains($1) ? 1 : 0) }
    }

    private static func join(_ left: String, _ right: String) -> String {
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        return left + " " + right
    }
}
