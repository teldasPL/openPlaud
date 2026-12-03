import Foundation
import SwiftData

enum RecordingSource: String, Codable {
    case plaud, file, note, device   // device = pobrane bezpośrednio z Plauda przez Bluetooth
}

enum RecordingStatus: String, Codable {
    case new, downloading, converting, transcribing, summarizing, done, failed

    var label: String {
        switch self {
        case .new: return "Nowe"
        case .downloading: return "Pobieranie…"
        case .converting: return "Przygotowanie audio…"
        case .transcribing: return "Transkrypcja…"
        case .summarizing: return "Podsumowanie…"
        case .done: return "Gotowe"
        case .failed: return "Błąd"
        }
    }

    var isWorking: Bool {
        [.downloading, .converting, .transcribing, .summarizing].contains(self)
    }
}

struct Segment: Codable, Hashable, Identifiable {
    var start: Double
    var end: Double
    var text: String
    var id: Double { start }
}

@Model
final class Recording {
    @Attribute(.unique) var id: String
    var plaudId: String?
    var title: String
    var createdAt: Date
    var duration: Double
    var sourceRaw: String
    var statusRaw: String
    /// Nazwa pliku WAV 16 kHz w folderze nagrań (Storage.recordingsDir).
    var audioFileName: String?
    var segmentsData: Data?
    var summary: String?
    var summaryTemplateName: String?
    var notes: String
    var errorMessage: String?
    var transcribedAt: Date?
    var summarizedAt: Date?

    init(id: String = UUID().uuidString,
         plaudId: String? = nil,
         title: String,
         createdAt: Date = .now,
         duration: Double = 0,
         source: RecordingSource,
         status: RecordingStatus = .new,
         notes: String = "") {
        self.id = id
        self.plaudId = plaudId
        self.title = title
        self.createdAt = createdAt
        self.duration = duration
        self.sourceRaw = source.rawValue
        self.statusRaw = status.rawValue
        self.notes = notes
    }

    var source: RecordingSource {
        RecordingSource(rawValue: sourceRaw) ?? .file
    }

    var status: RecordingStatus {
        get { RecordingStatus(rawValue: statusRaw) ?? .new }
        set { statusRaw = newValue.rawValue }
    }

    var segments: [Segment] {
        get {
            guard let segmentsData else { return [] }
            return (try? JSONDecoder().decode([Segment].self, from: segmentsData)) ?? []
        }
        set { segmentsData = try? JSONEncoder().encode(newValue) }
    }

    var audioURL: URL? {
        audioFileName.map { Storage.recordingsDir.appendingPathComponent($0) }
    }

    var hasTranscript: Bool { segmentsData != nil }

    /// Transkrypcja z znacznikami czasu — format dla modeli AI i eksportu.
    var transcriptText: String {
        segments.map { "[\(Format.clock($0.start))] \($0.text)" }.joined(separator: "\n")
    }

    var searchableText: String {
        [title, notes, summary ?? "", segments.map(\.text).joined(separator: " ")].joined(separator: " ")
    }
}

enum Format {
    static func clock(_ seconds: Double) -> String {
        let t = Int(max(0, seconds))
        return t >= 3600
            ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60)
            : String(format: "%d:%02d", t / 60, t % 60)
    }

    static func duration(_ seconds: Double) -> String {
        let t = Int(seconds)
        if t >= 3600 { return "\(t / 3600) h \(t % 3600 / 60) min" }
        if t >= 60 { return "\(t / 60) min" }
        return "\(t) s"
    }
}

enum Storage {
    static var recordingsDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Recordings", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var url = dir
            var values = URLResourceValues()
            values.isExcludedFromBackup = false
            try? url.setResourceValues(values)
        }
        return dir
    }

    static var tempDir: URL { FileManager.default.temporaryDirectory }
}
