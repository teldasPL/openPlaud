import Foundation
import SwiftData
import UIKit

/// Kolejka przetwarzania: PLAUD → audio 16 kHz → transkrypcja lokalna → podsumowanie online.
/// Jedno zadanie naraz. Wersja 0.2: po wyjściu z aplikacji praca trwa dalej (BackgroundWork, iOS 26+),
/// przerwane zadania wracają do kolejki po ponownym otwarciu.
@MainActor
final class Processor: ObservableObject {
    static let shared = Processor()

    @Published private(set) var currentTitle: String?
    @Published private(set) var currentRecordingID: String?
    /// Początek bieżącego kroku i przewidywany czas (s) — do szacowania „pozostało ok. X min”.
    @Published private(set) var stepStartedAt: Date?
    @Published private(set) var stepEstimate: Double = 0
    @Published private(set) var stepText = "" { didSet { reportBackground() } }
    @Published private(set) var progress: Double = 0 { didSet { reportBackground() } }
    @Published private(set) var queueCount = 0
    @Published var lastError: String?
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncAt: Date?

    private var queue: [String] = []   // id nagrań
    private var running = false
    private var workTask: Task<Void, Never>?
    private var lastBackgroundReport = Date.distantPast
    private weak var context: ModelContext?

    func attach(_ context: ModelContext) {
        guard self.context == nil else { return }
        self.context = context
        recoverInterrupted()
    }

    /// Nagrania przerwane w trakcie (aplikacja zamknięta przez iOS) wracają do kolejki.
    private func recoverInterrupted() {
        guard let context, let all = try? context.fetch(FetchDescriptor<Recording>()) else { return }
        let stuck = all.filter { $0.status.isWorking }.sorted { $0.createdAt < $1.createdAt }
        guard !stuck.isEmpty else { return }
        Log.add("Wznawiam \(stuck.count) przerwanych zadań")
        for rec in stuck {
            rec.status = .new
            if !queue.contains(rec.id) { queue.append(rec.id) }   // start po otwarciu aplikacji (resume)
        }
        queueCount = queue.count
        try? context.save()
    }

    // MARK: - Synchronizacja z PLAUD

    /// Zwraca liczbę nowych nagrań. W tle (odświeżanie iOS, ok. 30 s) tylko pobieramy listę —
    /// ciężką pracę zaczynamy na pierwszym planie albo w zadaniu „dokończ w tle”.
    @discardableResult
    func syncPlaud(fromBackground: Bool = false) async -> Int {
        guard let context, PlaudClient.shared.isConnected, !isSyncing else { return 0 }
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
            if firstSync { settings.autoProcessSince = settings.lastSyncTimestamp }
            lastSyncAt = .now
            if !added.isEmpty { Log.add("PLAUD: nowe nagrania: \(added.count)") }
            // Przy pierwszej synchronizacji nie przetwarzamy całego archiwum automatycznie.
            if !firstSync && settings.autoTranscribe && !fromBackground {
                added.sorted { $0.createdAt < $1.createdAt }.forEach { enqueue($0) }
            }
            return added.count
        } catch {
            Log.add("PLAUD: błąd synchronizacji: \(error.localizedDescription)")
            if !fromBackground { lastError = error.localizedDescription }
            BackgroundWork.shared.notifyProblem(title: "Nie mogę pobrać nagrań z PLAUD",
                                                body: error.localizedDescription, key: "sync")
            return 0
        }
    }

    /// Nowe nagrania pobrane w tle (status „Nowe”), które czekają na przetworzenie.
    func enqueuePendingNew() {
        guard let context, AppSettings.shared.autoTranscribe, AppSettings.shared.lastSyncTimestamp > 0 else { return }
        let plaud = RecordingSource.plaud.rawValue
        let new = RecordingStatus.new.rawValue
        let since = AppSettings.shared.autoProcessSince
        if since == 0 {
            // Aktualizacja z 0.1: nie przetwarzamy automatycznie całego archiwum — tylko nagrania od teraz.
            AppSettings.shared.autoProcessSince = Date().timeIntervalSince1970
            return
        }
        guard let pending = try? context.fetch(FetchDescriptor<Recording>(
            predicate: #Predicate { $0.sourceRaw == plaud && $0.statusRaw == new })) else { return }
        pending.filter { !$0.hasTranscript && $0.createdAt.timeIntervalSince1970 >= since }
            .sorted { $0.createdAt < $1.createdAt }
            .forEach { enqueue($0) }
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

    /// Nagranie pobrane bezpośrednio z Plauda (Bluetooth): plik Ogg → kolejka transkrypcji.
    func importDeviceRecording(_ ogg: URL, startedAt: Date, sessionId: UInt32) {
        guard let context else { return }
        let id = "device-\(sessionId)"
        if let existing = try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })), !existing.isEmpty {
            return
        }
        let title = "Nagranie \(startedAt.formatted(date: .abbreviated, time: .shortened))"
        let rec = Recording(id: id, title: title, createdAt: startedAt, source: .device)
        context.insert(rec)
        try? context.save()
        if AppSettings.shared.autoTranscribe {
            enqueue(rec, sourceFile: ogg)
        } else {
            pendingSourceFiles[rec.id] = ogg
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
        startQueueIfNeeded()
    }

    private func startQueueIfNeeded() {
        // Ciężką pracę zaczynamy tylko na pierwszym planie — wtedy iOS pozwala ją dokończyć w tle.
        guard !running, !queue.isEmpty, UIApplication.shared.applicationState != .background else { return }
        workTask = Task { await runQueue() }
    }

    /// Aplikacja wróciła na pierwszy plan — dokończ to, co zostało w kolejce.
    func resume() {
        startQueueIfNeeded()
    }

    /// Praca w zadaniu iOS „przetwarzanie w tle” (gdy telefon leży, zwykle przy ładowaniu).
    /// Zwraca true, jeśli kolejka została opróżniona.
    func runInBackgroundTask() async -> Bool {
        enqueuePendingNew()
        guard !running, !queue.isEmpty else { return queue.isEmpty }
        Log.add("Przetwarzanie w tle: \(queue.count) w kolejce")
        let task = Task { await runQueue() }
        workTask = task
        await task.value
        return queue.isEmpty
    }

    /// iOS kończy czas pracy w tle: przerywamy bieżące zadanie, wróci do kolejki po otwarciu aplikacji.
    func backgroundTimeExpired() {
        workTask?.cancel()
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
        var success = true
        defer {
            running = false
            workTask = nil
            UIApplication.shared.isIdleTimerDisabled = false
            finishUI()
            BackgroundWork.shared.endContinuedProcessing(success: success)
        }
        BackgroundWork.shared.beginContinuedProcessing(title: "Nagrania w kolejce: \(queue.count)")
        while !queue.isEmpty {
            if Task.isCancelled { success = false; break }
            let id = queue.removeFirst()
            queueCount = queue.count + 1
            guard let rec = try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })).first else { continue }
            let finished = await process(rec)
            try? context.save()
            if !finished {
                // Przerwane (koniec czasu w tle) — wraca na początek kolejki.
                queue.insert(id, at: 0)
                success = false
                break
            }
            if rec.status == .done && UIApplication.shared.applicationState != .active {
                BackgroundWork.shared.notify(title: "Gotowe: \(rec.title)",
                                             body: rec.summary != nil ? "Transkrypcja i podsumowanie są gotowe." : "Transkrypcja jest gotowa.")
            }
        }
        queueCount = queue.count
    }

    /// Zwraca false, jeśli praca została przerwana (np. iOS zakończył czas w tle).
    private func process(_ rec: Recording) async -> Bool {
        let settings = AppSettings.shared
        currentTitle = rec.title
        currentRecordingID = rec.id
        rec.errorMessage = nil
        do {
            // 1. Audio
            if rec.audioURL.map({ FileManager.default.fileExists(atPath: $0.path) }) != true {
                var source = pendingSourceFiles.removeValue(forKey: rec.id)
                if source == nil, rec.source == .device {
                    // Plik z Plauda (Bluetooth) czeka w folderze pobrań także po ponownym uruchomieniu aplikacji.
                    let saved = PlaudDirect.downloadsDir.appendingPathComponent("plaud_\(rec.id.replacingOccurrences(of: "device-", with: "")).ogg")
                    if FileManager.default.fileExists(atPath: saved.path) { source = saved }
                }
                if source == nil, let pid = rec.plaudId {
                    set(rec, .downloading, "Pobieranie z PLAUD…", 0)
                    source = try await PlaudClient.shared.downloadAudio(fileID: pid)
                }
                guard let src = source else { throw AudioConverter.ConvertError.unreadable }
                set(rec, .converting, "Przygotowanie audio…", 0)
                let name = "\(rec.id).wav"
                let dest = Storage.recordingsDir.appendingPathComponent(name)
                let duration = try await Task.detached(priority: .userInitiated) {
                    try AudioConverter.toWav16k(src: src, dest: dest) { p in
                        Task { @MainActor in Processor.shared.progress = p }
                    }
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
            if settings.autoSummarize && !settings.summariesReady && rec.summary == nil && rec.hasTranscript {
                Log.add("Podsumowanie pominięte (\(rec.title)): brak klucza API lub nazwy modelu w Ustawieniach")
                BackgroundWork.shared.notifyProblem(title: "Podsumowanie pominięte",
                                                    body: "Wpisz klucz API w Ustawieniach openPlaud → Podsumowania.")
                lastError = "Podsumowanie pominięte: wpisz klucz API i model w Ustawieniach → Podsumowania, potem „Sprawdź połączenie z AI”."
            }
            if settings.autoSummarize && settings.summariesReady && rec.summary == nil && rec.hasTranscript {
                await summarize(rec, template: TemplateStore.shared.template(id: settings.defaultTemplateID))
                if rec.status == .failed { return true }
            }
            rec.status = .done
            Log.add("Gotowe: \(rec.title)")
            return true
        } catch is CancellationError {
            rec.status = .new
            Log.add("Przerwano: \(rec.title) — dokończę później")
            return false
        } catch {
            if Task.isCancelled {
                rec.status = .new
                Log.add("Przerwano: \(rec.title) — dokończę później")
                return false
            }
            rec.status = .failed
            rec.errorMessage = error.localizedDescription
            lastError = "\(rec.title): \(error.localizedDescription)"
            Log.add("Błąd: \(rec.title): \(error.localizedDescription)")
            BackgroundWork.shared.notifyProblem(title: "Nie udało się przetworzyć: \(rec.title)",
                                                body: error.localizedDescription)
            return true
        }
    }

    private func summarize(_ rec: Recording, template: SummaryTemplate) async {
        set(rec, .summarizing, "Podsumowanie…", 0.01)
        currentTitle = rec.title
        currentRecordingID = rec.id
        let transcript = rec.hasTranscript ? rec.transcriptText : rec.notes
        // Usługa AI nie podaje postępu — szacujemy go z długości transkrypcji (ok. 20 s + 10 s na 10 tys. znaków)
        // i zatrzymujemy na 95%, dopóki nie przyjdzie odpowiedź.
        let estimate = 20 + Double(transcript.count) / 1_000
        stepEstimate = estimate
        let started = Date()
        let recID = rec.id
        let ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            Task { @MainActor in
                let p = Processor.shared
                guard p.currentRecordingID == recID, p.stepText.hasPrefix("Podsumowanie") || p.stepText.hasPrefix("Łączenie") else { return }
                p.progress = min(0.95, max(p.progress, Date().timeIntervalSince(started) / estimate))
            }
        }
        defer { ticker.invalidate() }
        do {
            let text = try await Summarizer.summarize(
                title: rec.title, date: rec.createdAt,
                transcript: transcript,
                notes: rec.hasTranscript ? rec.notes : "",
                template: template, settings: AppSettings.shared
            ) { [weak self] step in
                let model = Summarizer.lastModelUsed.map { " (\($0))" } ?? ""
                self?.stepText = step.hasSuffix("…") ? String(step.dropLast()) + model + "…" : step + model
            }
            progress = 1
            rec.summary = text
            rec.summaryTemplateName = template.name
            rec.summarizedAt = .now
            rec.status = .done
        } catch {
            rec.status = .failed
            rec.errorMessage = error.localizedDescription
            lastError = "\(rec.title): \(error.localizedDescription)"
            Log.add("Podsumowanie — błąd (\(rec.title)): \(error.localizedDescription)")
            BackgroundWork.shared.notifyProblem(title: "Podsumowanie nie powstało: \(rec.title)",
                                                body: error.localizedDescription)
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

    /// Postęp dla paska iOS przy pracy w tle (nie częściej niż co sekundę).
    private func reportBackground() {
        guard let title = currentTitle, Date().timeIntervalSince(lastBackgroundReport) >= 1 else { return }
        lastBackgroundReport = .now
        BackgroundWork.shared.updateContinued(title: title, step: stepText, progress: progress)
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
