import Foundation

/// Czyści typowe halucynacje Whispera (wyniki T2): pętle znaków, powtarzane krótkie frazy na ciszy,
/// „napisy” z filmów, znaki cyrylicy w polskich słowach, etykiety mówców typu „M.S.:”.
enum HallucinationFilter {
    private static let subtitlePhrases = [
        "napisy wykonane przez", "napisy stworzone przez", "amara.org", "dzięki za obejrzenie",
        "dziękuję za obejrzenie", "subskrybuj", "zasubskrybuj", "dziękuję za uwagę", "tłumaczenie:",
    ]

    private static let cyrillicToLatin: [Character: Character] = [
        "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "т": "t",
        "и": "i", "к": "k", "м": "m", "н": "n", "А": "A", "Е": "E", "О": "O", "Р": "P",
        "С": "C", "Т": "T", "Х": "X", "К": "K", "М": "M", "Н": "H",
    ]

    static func clean(_ segments: [Segment]) -> [Segment] {
        var out: [Segment] = []
        var repeatCount = 0
        for seg in segments.sorted(by: { $0.start < $1.start }) {
            var text = normalize(seg.text)
            text = collapseCharLoops(text)
            guard !text.isEmpty, !isSubtitleArtifact(text), !isWordLoop(text) else { continue }

            // Ta sama krótka fraza kilka razy z rzędu („Tak.”, „Dzień dobry.”) — zostaw pierwszą.
            if let last = out.last, isShort(text), last.text.lowercased() == text.lowercased() {
                repeatCount += 1
                if repeatCount >= 1 { continue }
            } else {
                repeatCount = 0
            }
            out.append(Segment(start: seg.start, end: seg.end, text: text))
        }
        return out
    }

    private static func normalize(_ raw: String) -> String {
        var t = String(raw.map { cyrillicToLatin[$0] ?? $0 })
        t = t.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^\s*-\s*"#, with: "", options: .regularExpression)
        // Wymyślone etykiety mówców na początku: „M.S.:”, „A.:”
        t = t.replacingOccurrences(of: #"^[A-ZĄĆĘŁŃÓŚŹŻ]\.(?:[A-ZĄĆĘŁŃÓŚŹŻ]\.)?:\s*"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// „…ch…ch…ch…ch…” → usuwa powtórzony fragment, jeśli powtarza się 5+ razy.
    private static func collapseCharLoops(_ t: String) -> String {
        let collapsed = t.replacingOccurrences(of: #"(.{1,6}?)\1{4,}"#, with: "$1", options: .regularExpression)
        // Jeśli po zwinięciu został głównie szum — odrzuć.
        let letters = collapsed.filter(\.isLetter).count
        return letters < 2 ? "" : collapsed.trimmingCharacters(in: .whitespaces)
    }

    private static func isSubtitleArtifact(_ t: String) -> Bool {
        let lower = t.lowercased()
        return subtitlePhrases.contains { lower.contains($0) } && t.count < 80
    }

    /// Długi segment z bardzo małą liczbą różnych słów = pętla dekodera.
    private static func isWordLoop(_ t: String) -> Bool {
        let words = t.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard words.count >= 12 else { return false }
        return Double(Set(words).count) / Double(words.count) < 0.3
    }

    private static func isShort(_ t: String) -> Bool {
        t.split(separator: " ").count <= 3
    }
}
