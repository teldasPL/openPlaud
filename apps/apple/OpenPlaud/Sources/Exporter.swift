import Foundation

/// Eksport nagrania: Markdown (podsumowanie + notatki + transkrypcja), TXT, SRT.
enum Exporter {
    static func markdownFile(for rec: Recording) -> URL? {
        var md = "# \(rec.title)\n\n"
        md += "\(rec.createdAt.formatted(date: .long, time: .shortened))"
        if rec.duration > 0 { md += " · \(Format.duration(rec.duration))" }
        md += "\n\n"
        if let summary = rec.summary { md += "\(summary)\n\n" }
        if !rec.notes.isEmpty { md += "## Moje notatki\n\n\(rec.notes)\n\n" }
        if rec.hasTranscript { md += "## Transkrypcja\n\n\(rec.transcriptText)\n" }
        return write(md, name: rec.title, ext: "md")
    }

    static func textFile(for rec: Recording) -> URL? {
        guard rec.hasTranscript else { return nil }
        return write(rec.transcriptText, name: rec.title, ext: "txt")
    }

    static func srtFile(for rec: Recording) -> URL? {
        guard rec.hasTranscript else { return nil }
        func t(_ s: Double) -> String {
            let ms = Int((s * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        let srt = rec.segments.enumerated().map { i, s in "\(i + 1)\n\(t(s.start)) --> \(t(s.end))\n\(s.text)\n" }
            .joined(separator: "\n")
        return write(srt, name: rec.title, ext: "srt")
    }

    private static func write(_ text: String, name: String, ext: String) -> URL? {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = Storage.tempDir.appendingPathComponent("\(safe.prefix(80)).\(ext)")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
