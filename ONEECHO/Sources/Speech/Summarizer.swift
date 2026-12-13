import Foundation

/// Extractive summary that runs entirely on device: score sentences by term
/// frequency, then keep the strongest few in their original order.
enum Summarizer {
    static func summary(_ text: String, duration: TimeInterval) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let sentences = segments(clean)
        guard sentences.count > 1 else { return clean }

        var frequency: [String: Int] = [:]
        for token in tokens(clean) {
            frequency[token, default: 0] += 1
        }

        let scored: [(index: Int, score: Double)] = sentences.enumerated().map { index, sentence in
            let words = tokens(sentence)
            guard !words.isEmpty else { return (index, 0) }
            let mass = words.reduce(0.0) { $0 + Double(frequency[$1] ?? 0) }
            let lengthPenalty = sqrt(Double(words.count))
            let positional = index == 0 ? 1.3 : 1.0 + Double(sentences.count - index) / Double(sentences.count) * 0.25
            return (index, mass / lengthPenalty * positional)
        }

        let limit = min(3, max(1, sentences.count / 3))
        let chosen = scored.sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0.index }
            .sorted()

        let picked = chosen.map { sentences[$0] }
        var lines: [String] = []
        lines.append("Tóm tắt \(Fmt.humanDuration(duration)) ghi âm, \(Fmt.words(clean)) từ.")
        lines.append(contentsOf: picked)
        return lines.joined(separator: "\n")
    }

    // MARK: - Internals

    private static func segments(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == "." || character == "!" || character == "?" || character == "\n" || character == "…" {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 12 { result.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if tail.count >= 12 { result.append(tail) }
        return result
    }

    private static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count > 1 && !stopwords.contains($0) }
    }

    private static let stopwords: Set<String> = [
        "và", "là", "của", "có", "không", "được", "cho", "với", "này", "đó", "thì", "mà",
        "những", "các", "một", "để", "trong", "khi", "ra", "vào", "lên", "xuống", "rồi",
        "nên", "như", "tôi", "bạn", "anh", "chị", "em", "nó", "họ", "chúng", "ta", "mình",
        "cũng", "đã", "sẽ", "đang", "bị", "ở", "từ", "đến", "về", "cái", "thế", "nữa",
        "vậy", "à", "ừ", "ờ", "nhé", "nhưng", "hay", "hoặc", "vì", "nếu", "do", "bằng",
        "the", "a", "an", "and", "or", "but", "if", "then", "that", "this", "these", "those",
        "is", "are", "was", "were", "be", "been", "being", "to", "of", "in", "on", "at",
        "for", "with", "as", "by", "it", "its", "i", "you", "he", "she", "they", "we",
        "my", "your", "his", "her", "their", "our", "not", "no", "yes", "so", "do", "does",
        "did", "have", "has", "had", "will", "would", "can", "could", "should", "about",
        "just", "very", "really", "also", "there", "here", "what", "when", "where", "who",
        "how", "why", "from", "into", "than", "them", "us", "me", "him", "her", "up", "out"
    ]
}
