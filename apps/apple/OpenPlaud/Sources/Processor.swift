import Foundation
import SwiftData
import UIKit

/// Kolejka przetwarzania: PLAUD → audio 16 kHz → transkrypcja lokalna → podsumowanie online.
/// Działa jedno zadanie naraz, na pierwszym planie (praca w tle — wersja 0.2).
@MainActor
final class Processor: ObservableObject {
    static let shared = Processor()

    @Published private(set) var currentTitle: String?
    @Published private(set) var currentRecordingID: String?
    /// Początek bieżącego kroku i przewidywany czas (s) — do szacowania „pozostało ok. X min”.
    @Published private(set) var stepStartedAt: Date?
    @Published private(set) var stepEstimate: Double = 0
    @Published private(set) var stepText = ""
    @Published private(set) var progress: Double = 0
    @Published private(set) var queueCount = 0
    @Published var lastError: String?
    @Published private(set) var isSyncing = false

    private var queue: [String] = []   // id nagrań
    private var running = false
    private weak var context: ModelContext?

    func attach(_ context: ModelContext) { self.context = context }

    // MARK: - Synchronizacja z PLAUD

    func syncPlaud() async {
        guard let context, PlaudClient.shared.isConnected, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let settings = AppSettings.shared
        let firstSync = settings.lastSyncTimestamp == 0
        do {
            var added: [Recording] = []
            for page in 1...4 {
                let files = try await PlaudClient.shared.listFiles(page: page, pageSize: 50)
                var foundExisting = false
                for f in files {
                    let pid: String? = f.id
                    let existing = try context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.plaudId == pid }))
                    if !existing.isEmpty { foundExisting = true; continue }
                    let rec = Recording(id: "plaud-\(f.id)", plaudId: f.id, title: f.name, createdAt: f.startAt,
                                        duration: f.durationSeconds, source: .plaud)
                    context.insert(rec)
                    added.append(rec)
                }
                if foundExisting || files.count < 50 { break }
            }
            try context.save()
            settings.lastSyncTimestamp = Date().timeIntervalSince1970
            // Przy pierwszej synchronizacji nie przetwarzamy całego archiwum automatycznie.
            if !firstSync && settings.autoTranscribe {
                added.sorted { $0.createdAt < $1.createdAt }.forEach { enqueue($0) }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Import i notatki

    func importFile(_ url: URL) {
        guard let context else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let rec = Recording(title: url.deletingPathExtension().lastPathComponent, source: .file)
        let tmp = Storage.tempDir.appendingPathComponent("\(rec.id).\(url.pathExtension)")
        do {
            try? FileManager.default.removeItem(at: tmp)
            try FileManager.default.copyItem(at: url, to: tmp)
            context.insert(rec)
            try context.save()
            enqueue(rec, sourceFile: tmp)
        } catch {
            lastError = "Import nieudany: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func newNote() -> Recording? {
        guard let context else { return nil }
        let rec = Recording(title: "Notatka \(Date().formatted(date: .abbreviated, time: .shortened))", source: .note, status: .done)
        context.insert(rec)
        try? context.save()
        return rec
    }

    // MARK: - Kolejka

    private var pendingSourceFiles: [String: URL] = [:]

    func enqueue(_ rec: Recording, sourceFile: URL? = nil) {
        if let sourceFile { pendingSourceFiles[rec.id] = sourceFile }
        guard !queue.contains(rec.id) else { return }
        queue.append(rec.id)
        queueCount = queue.count
        Task { await runQueue() }
    }

    func resummarize(_ rec: Recording, template: SummaryTemplate) {
        Task {
            guard !running else { lastError = "Poczekaj na zakończenie bieżącego zadania."; return }
            running = true
            UIApplication.shared.isIdleTimerDisabled = true
            defer { running = false; UIApplication.shared.isIdleTimerDisabled = false; finishUI() }
            await summarize(rec, template: template)
        }
    }

    func retranscribe(_ rec: Recording) {
        rec.segmentsData = nil
        rec.status = .new
        enqueue(rec)
    }

    private func runQueue() async {
        guard !running, let context else { return }
        running = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            running = false
            UIApplication.shared.isIdleTimerDisabled = false
            finishUI()
        }
        while !queue.isEmpty {
            let id = queue.removeFirst()
            queueCount = queue.count + 1
            guard let rec = try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })).first else { continue }
            await process(rec)
            try? context.save()
        }
        queueCount = 0
    }

    private func process(_ rec: Recording) async {
        let settings = AppSettings.shared
        currentTitle = rec.title
        currentRecordingID = rec.id
        rec.errorMessage = nil
        do {
            // 1. Audio
            if rec.audioURL.map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
                var source = pendingSourceFiles.removeValue(forKey: rec.id)
                if source == nil, let pid = rec.plaudId {
                    set(rec, .downloading, "Pobieranie z PLAUD…", 0)
                    source = try await PlaudClient.shared.downloadAudio(fileID: pid)
                }
                guard let src = source else { throw AudioConverter.ConvertError.unreadable }
                set(rec, .converting, "Przygotowanie audio…", 0)
                let name = "\(rec.id).wav"
                let dest = Storage.recordingsDir.appendingPathComponent(name)
                let duration = try await Task.detached(priority: .userInitiated) {
                    try AudioConverter.toWav16k(src: src, dest: dest)
                }.value
                try? FileManager.default.removeItem(at: src)
                rec.audioFileName = name
                if rec.duration == 0 { rec.duration = duration }
                try? context?.save()
            }

            // 2. Transkrypcja lokalna
            if !rec.hasTranscript, let wav = rec.audioURL {
                set(rec, .transcribing, "Transkrypcja…", 0)
                // T2: 1 h nagrania ≈ 15 min na iPhonie 15 Pro (+ ładowanie modelu)
                stepEstimate = max(60, rec.duration * 0.25) + (Transcriber.shared.loadedModel == nil ? 120 : 0)
                let segments = try await Transcriber.shared.transcribe(
                    wav: wav, model: settings.whisperModel, language: settings.language,
                    vocabulary: settings.vocabularyTerms
                ) { [weak self] p, text in
                    self?.progress = p
                    self?.stepText = text
                }
                rec.segments = segments
                rec.transcribedAt = .now
                try? context?.save()
            }

            // 3. Podsumowanie online (jeśli skonfigurowane)
            if settings.autoSummarize && settings.summariesReady && rec.summary == nil && rec.hasTranscript {
                await summarize(rec, template: TemplateStore.shared.template(id: settings.defaultTemplateID))
                if rec.status == .failed { return }
            }
            rec.status = .done
        } catch {
            rec.status = .failed
            rec.errorMessage = error.localizedDescription
            lastError = "\(rec.title): \(error.localizedDescription)"
        }
    }

    private func summarize(_ rec: Recording, template: SummaryTemplate) async {
        set(rec, .summarizing, "Podsumowanie…", 0)
        currentTitle = rec.title
        currentRecordingID = rec.id
        stepEstimate = 60
        do {
            let text = try await Summarizer.summarize(
                title: rec.title, date: rec.createdAt,
                transcript: rec.hasTranscript ? rec.transcriptText : rec.notes,
                notes: rec.hasTranscript ? rec.notes : "",
                template: template, settings: AppSettings.shared
            ) { [weak self] step in self?.stepText = step }
            rec.summary = text
            rec.summaryTemplateName = template.name
            rec.summarizedAt = .now
            rec.status = .done
        } catch {
            rec.status = .failed
            rec.errorMessage = error.localizedDescription
            lastError = "\(rec.title): \(error.localizedDescription)"
        }
        try? context?.save()
    }

    private func set(_ rec: Recording, _ status: RecordingStatus, _ text: String, _ p: Double) {
        rec.status = status
        stepText = text
        progress = p
        stepStartedAt = .now
        stepEstimate = status == .downloading ? 20 : (status == .converting ? max(10, rec.duration * 0.02) : 0)
    }

    private func finishUI() {
        currentTitle = nil
        currentRecordingID = nil
        stepText = ""
        progress = 0
        stepStartedAt = nil
        stepEstimate = 0
    }

    /// „pozostało ok. X min” — z postępu, a gdy go jeszcze nie ma, z szacunku na podstawie długości nagrania.
    func remainingText(now: Date = .now) -> String? {
        guard let start = stepStartedAt else { return nil }
        let elapsed = now.timeIntervalSince(start)
        let remaining: Double
        if progress > 0.05 {
            remaining = elapsed * (1 - progress) / progress
        } else if stepEstimate > 0 {
            remaining = max(0, stepEstimate - elapsed)
        } else {
            return nil
        }
        if remaining < 60 { return "pozostało mniej niż minuta" }
        let minutes = Int((remaining / 60).rounded(.up))
        return minutes >= 60 ? "pozostało ok. \(minutes / 60) h \(minutes % 60) min" : "pozostało ok. \(minutes) min"
    }

    func elapsedText(now: Date = .now) -> String {
        guard let start = stepStartedAt else { return "" }
        return "trwa \(Format.clock(now.timeIntervalSince(start)))"
    }
}
